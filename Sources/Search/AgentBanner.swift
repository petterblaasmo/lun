import SwiftUI

// What the window shows of a coding agent (AgentControl). When one
// connects, the question, rising from the foot of the window with the
// page's own questions, in the window it asked in only. Never anything over
// the page after that: while it is allowed, the tab it is working in wears
// a dot on its icon's corner (AgentMark), moving with it from tab to tab and
// gone once it is idle; its Stop is on a card at the foot of the column,
// drawn as "Update ready" is — or on a pill at the far end of the strip when
// the tabs are across the top — one for each agent allowed in the window,
// while they work and for a minute after, folded away while they rest
// (AgentControl.rest) and back with the next request; and File › Stop Agent,
// for every one, for as long as one is connected. Not on the tab's row,
// where it covered the title.
//
// Neither the question nor its buttons take the keys: Return never allows,
// and nothing an agent sends reaches these buttons, which only a click of
// yours presses: a press through Accessibility, with no mouse event in the
// window behind it, is ignored (AgentRules.isClick). Mouse events made up by
// another process trusted with Accessibility and input are out of scope.

struct AgentBar: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var agents = AgentControl.shared

    var body: some View {
        Group {
            // Which window it asked in is the session's to say, once it has
            // said hello: watched there, not here.
            if let session = agents.asking {
                AgentSessionBar(session: session, browser: browser)
                    .transition(.bar(.bottom))
            }
        }
        .animation(Motion.settle, value: agents.asking?.id)
    }
}

private struct AgentSessionBar: View {
    @ObservedObject var session: AgentSession
    let browser: Browser

    var body: some View {
        if session.browser === browser, session.consent.state == .asking {
            AgentQuestion(session: session)
        }
    }
}

/// Connected, in the chrome: a card at the foot of the column, drawn as
/// "Update ready" is (`.row`), a mark there when the column is icons only
/// (`.icon`), or a pill at the far end of the strip, as the update's
/// (`.door`). One for each agent allowed in the window, each with the Stop
/// for that agent alone, and its own pages under it: a row each on the
/// card, an icon each under the mark (three, then how many more), a menu
/// from the pill. One that needs you says so, on the card and on the row of
/// the page it asks about (AgentNeeds).
struct AgentStatus: View {
    enum Style { case row, icon, door }
    @ObservedObject var browser: Browser
    let style: Style
    /// Between one agent's and the next's.
    var spacing: CGFloat = 2
    @ObservedObject private var agents = AgentControl.shared

    var body: some View {
        let shown = agents.resting ? [] : agents.shown(in: browser)
        if !shown.isEmpty {
            let faces = ForEach(shown) {
                AgentStatusFace(session: $0, style: style, prefs: browser.prefs, layout: browser.layout)
            }
            Group {
                if style == .door {
                    HStack(spacing: spacing) { faces }
                } else {
                    VStack(spacing: spacing) { faces }
                }
            }
            .environment(\.spaceTint, browser.washSpace.tint)
        }
    }

    /// A page's row on the card.
    static let tabRow: CGFloat = 24
    /// Rows on a card before "Show all".
    static let most = 5
    /// Icons under the mark in a column of icons, before "+n".
    static let mostIcons = 3

    /// How many of `count` pages a card lists, and whether a row says
    /// "Show all" (or, all shown, "Show fewer").
    static func listed(_ count: Int, all: Bool) -> (rows: Int, more: Bool) {
        count <= most ? (count, false) : (all ? count : most, true)
    }

    /// The card's height in the column: a row's, a line more for "Always
    /// allowed", a file saved or "Needs you", each, and its pages' rows.
    static func cardHeight(row: CGFloat, auto: Bool, saved: Bool = false, needs: Bool = false,
                           pages: Int = 0, all: Bool = false) -> CGFloat {
        let (rows, more) = listed(pages, all: all)
        let list = CGFloat(rows + (more ? 1 : 0)) * tabRow + (pages > 0 ? 4 : 0)
        return row + (auto ? 12 : 0) + (saved ? 12 : 0) + (needs ? 12 : 0) + list
    }

    /// Every card's in a window's column, each with the gap above the next.
    @MainActor
    static func cardsHeight(in browser: Browser, row: CGFloat, gap: CGFloat) -> CGFloat {
        let needs = AgentNeeds.shared
        return AgentControl.shared.shown(in: browser).reduce(0) {
            $0 + cardHeight(row: row, auto: $1.auto, saved: !$1.files.isEmpty, needs: needs.needs($1.id),
                            pages: $1.ownPages.count + $1.yourTabs.count, all: $1.showsAllPages) + gap
        }
    }
}

private struct AgentStatusFace: View {
    @ObservedObject var session: AgentSession
    let style: AgentStatus.Style
    @ObservedObject var prefs: Preferences
    /// Its window's, for the height of a row in its column.
    let layout: TabLayout
    @ObservedObject private var needs = AgentNeeds.shared
    @Environment(\.greys) private var greys
    @Environment(\.spaceTint) private var tint
    @State private var hovering = false

    var body: some View {
        if session.consent.state == .allowed {
            switch style {
            case .icon:
                VStack(spacing: 2) {
                    // The column's other small buttons: lit under the pointer,
                    // giving under the press. It was a bare symbol.
                    IconButton("stop.circle", label: "Stop \(session.client)", glyph: 13, weight: .regular, size: 28, hit: 28,
                               wash: greys.hover, tip: "") { [session] in AgentControl.shared.stop(session) }
                        .background(ClickSpot { [session] in session.stopButton = $0 })
                        .shortcutHelp("\(AgentWords.short(session)). Click to stop it.", "file.stopAgent")
                    icons
                }
            case .row: card
            case .door: pill
            }
        }
    }

    private var needsYou: Bool { needs.needs(session.id) }

    /// Working: the space's colour; quiet, muted.
    private var mark: some View {
        Image(systemName: "cursorarrow.rays")
            .foregroundStyle(session.busy || needsYou ? Palette.accent(tint) : Palette.muted)
    }

    private var stop: some View {
        CardButton(title: "Stop", act: { [session] in AgentControl.shared.stop(session) }) {
            ClickSpot { [session] in session.stopButton = $0 }
        }
        .shortcutHelp("Disconnect it. Its tabs stay where they are.", "file.stopAgent")
    }

    /// Let in without asking: always said, said out loud for a few seconds.
    private var always: some View {
        Text("Always allowed")
            .font(.system(size: 12, weight: session.justAdmitted ? .medium : .regular))
            .foregroundStyle(session.justAdmitted ? Palette.ink : Palette.muted)
            .lineLimit(1)
    }

    /// The column's: its name, short enough for the narrowest column, then
    /// a row for each of its pages, and for each tab of yours it worked in.
    private var card: some View {
        let pages = session.ownPages + session.yourTabs
        let (rows, more) = AgentStatus.listed(pages.count, all: session.showsAllPages)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                // The icon goes first when the column is too narrow for both:
                // the name is what must be read whole. Narrower still, as the
                // column goes down to Metrics.sideMin, the icon stands for it
                // alone rather than a cut name; the name is in the card's help.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        mark.font(.system(size: 12))
                        words
                    }
                    words
                    mark.font(.system(size: 12))
                }
                Spacer(minLength: 0)
                stop
            }
            .frame(height: AgentStatus.cardHeight(row: layout.sideRow, auto: session.auto, saved: session.files.last != nil,
                                                  needs: needsYou))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .help(AgentWords.short(session) + ". Stop disconnects it; its tabs stay.")
            if !pages.isEmpty {
                VStack(spacing: 0) {
                    ForEach(pages.prefix(rows)) { tab in
                        if session.own.contains(tab.id) {
                            AgentPageRow(tab: tab, client: session.client, need: needs.open(for: tab.id)) { [session] in
                                AgentControl.shared.look(at: tab, of: session)
                            }
                        } else {
                            AgentPageRow(tab: tab, client: session.client, need: needs.open(for: tab.id), yours: true) { [session] in
                                AgentControl.shared.go(to: tab, of: session)
                            }
                        }
                    }
                    if more { moreRow(pages.count) }
                }
                .padding(.bottom, 4)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(hovering ? greys.hover : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .animation(Motion.quick, value: hovering)
    }

    /// Past five pages: the rest, or back to five.
    private func moreRow(_ count: Int) -> some View {
        Button { [session] in AgentControl.shared.showAllPages(session, !session.showsAllPages) } label: {
            Text(session.showsAllPages ? "Show fewer" : "Show all \(count)")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, minHeight: AgentStatus.tabRow, alignment: .leading)
                .padding(.leading, 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives(to: 0.97))
        .focusable(false)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.client)
                .font(.system(size: prefs.sideTitle))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(hovering ? Palette.ink : Palette.muted)
            if needsYou { needsLine }
            if session.auto { always }
            if let file = session.files.last { saved(file) }
        }
    }

    /// Something it asked, waiting for you (AgentNeeds).
    private var needsLine: some View {
        Text("Needs you")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.accent(tint))
            .lineLimit(1)
    }

    /// Its pages under the mark, in a column of icons: three, then how
    /// many more. A click shows one.
    @ViewBuilder
    private var icons: some View {
        let pages = session.ownPages
        ForEach(pages.prefix(AgentStatus.mostIcons)) { tab in
            AgentPageIcon(tab: tab, session: session, needs: needs.open(for: tab.id) != nil)
        }
        if pages.count > AgentStatus.mostIcons {
            Menu {
                ForEach(pages.dropFirst(AgentStatus.mostIcons)) { tab in
                    Button(AgentPageRow.name(of: tab)) { [session] in AgentControl.shared.look(at: tab, of: session) }
                }
            } label: {
                Text("+\(pages.count - AgentStatus.mostIcons)")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28, height: 22)
        }
    }

    /// The last file it saved in its folder, with its size once it is
    /// there: said beside Stop, as a download of yours is in its list.
    private func saved(_ file: AgentFile) -> some View {
        let more = session.files.count > 1 ? " +\(session.files.count - 1)" : ""
        let state = file.failed ? "not saved" : file.done ? AgentFiles.size(file.bytes) : "saving…"
        return Text("\(file.name) · \(state)\(more)")
            .font(.system(size: 12))
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(file.name)
    }

    /// The strip's: the update's pill, with how many pages it has (a menu
    /// of them) and Stop at its end.
    private var pill: some View {
        HStack(spacing: 4) {
            mark.font(.system(size: 10, weight: .medium))
            Text(session.client)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(hovering ? Palette.ink : Palette.soft)
            if needsYou {
                Text("·").font(.system(size: 12)).foregroundStyle(Palette.muted)
                needsLine
            } else if session.auto {
                Text("·").font(.system(size: 12)).foregroundStyle(Palette.muted)
                always
            }
            if !session.ownPages.isEmpty { pagesMenu }
            stop.padding(.leading, 2)
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(Palette.ground.opacity(hovering ? 1 : 0.6), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(Capsule())
        .fixedSize()
        .onHover { hovering = $0 }
        .help(AgentWords.short(session) + ". Stop disconnects it; its tabs stay.")
        .animation(Motion.quick, value: hovering)
    }

    /// "· 2 tabs": a menu of them, each shown when picked.
    private var pagesMenu: some View {
        let pages = session.ownPages
        return Menu {
            ForEach(pages) { tab in
                Button((needs.open(for: tab.id) != nil ? "● " : "") + AgentPageRow.name(of: tab)) { [session] in
                    AgentControl.shared.look(at: tab, of: session)
                }
            }
        } label: {
            Text("· \(pages.count == 1 ? "1 tab" : "\(pages.count) tabs")")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// One of an agent's own pages, on its card: its icon, ringed as an
/// agent's, and its title; asked about, the ask's first line instead, with
/// a mark in the space's colour. A click shows it in your window's stage,
/// and its row is lit while it is there.
struct AgentPageRow: View {
    @ObservedObject var tab: Tab
    /// Whose page it is, as it calls itself.
    let client: String
    let need: AgentNeed?
    /// A tab of yours it worked in (a dev server's), rather than a page of
    /// its own: the row takes you to it.
    var yours = false
    let act: () -> Void
    /// Which page your window's stage shows, if any (AgentLab).
    @ObservedObject private var lab = AgentLab.shared
    /// A step held here, and whether the agent still waits on it.
    @ObservedObject private var asks = AgentAsk.shared
    @Environment(\.greys) private var greys
    @Environment(\.spaceTint) private var tint
    @State private var hovering = false

    /// What a page is called: its title, or failing that its address.
    @MainActor
    static func name(of tab: Tab) -> String {
        let title = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return tab.address?.host() ?? tab.address?.absoluteString ?? "New page"
    }

    private var line: String {
        guard let need else { return Self.name(of: tab) }
        return String(need.text.split(separator: "\n", omittingEmptySubsequences: true).first ?? Substring(need.text))
    }

    private var tip: String {
        if let need { return "\(client) needs you: \(need.text)" }
        if yours { return "\(Self.name(of: tab)) — your tab, which \(client) is using" }
        if tab.asYou { return "\(Self.name(of: tab)) — signed in as you" }
        return Self.name(of: tab)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: act) {
                HStack(spacing: 8) {
                    Mark(icon: tab.icon, letter: tab.monogram, size: 14, globe: true)
                        .overlay(alignment: .bottomTrailing) { if !yours { AgentMark(tab: tab) } }
                    if yours {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .accessibilityLabel("Your tab")
                    }
                    Text(line)
                        .font(.system(size: 12, weight: need == nil ? .regular : .medium))
                        .foregroundStyle(need != nil || hovering ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if tab.asYou, need == nil {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                            .accessibilityLabel("Signed in as you")
                    }
                    if need != nil, need?.kind != .submit {
                        badge
                    }
                }
                .padding(.leading, 2)
                .padding(.trailing, 4)
                .frame(maxWidth: .infinity, minHeight: AgentStatus.tabRow, maxHeight: AgentStatus.tabRow, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.98))
            .focusable(false)
            // A step held before it submits: answered here, as in the bar
            // over a page you watch (AgentAsk).
            if let need, need.kind == .submit {
                Menu {
                    if let question = asks.question(for: tab), !question.waiting {
                        Text(AgentAsk.Question.stopped)
                    }
                    Button("Submit") { AgentAsk.shared.allow(tab) }
                    Button("Don’t") { AgentAsk.shared.deny(tab) }
                } label: { badge }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.trailing, 4)
                    .help("Submit? " + (asks.question(for: tab)?.said ?? need.text))
            }
        }
        .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            .fill(lab.hosted === tab ? greys.wash : hovering ? greys.hover : .clear))
        .hovers($hovering)
        .help(tip)
    }

    private var badge: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(Palette.accent(tint))
            .accessibilityLabel("Needs you")
    }
}

/// One of an agent's own pages under its mark, in a column of icons.
private struct AgentPageIcon: View {
    @ObservedObject var tab: Tab
    let session: AgentSession
    let needs: Bool
    @Environment(\.greys) private var greys
    @Environment(\.spaceTint) private var tint
    @State private var hovering = false

    var body: some View {
        Button { [session] in AgentControl.shared.look(at: tab, of: session) } label: {
            Mark(icon: tab.icon, letter: tab.monogram, size: 14, globe: true)
                .overlay(alignment: .bottomTrailing) {
                    if needs {
                        Circle().fill(Palette.accent(tint)).frame(width: 6, height: 6)
                            .padding(1.5).background(Circle().fill(Palette.ground)).offset(x: 3, y: 3)
                    } else {
                        AgentMark(tab: tab)
                    }
                }
                .frame(width: 28, height: 22)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(hovering ? greys.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives(to: 0.95))
        .focusable(false)
        .hovers($hovering)
        .help(AgentPageRow.name(of: tab) + (needs ? " — needs you" : ""))
    }
}

/// On the icon's corner of an agent's tab, the row's layout never changing
/// for it: while the agent works there, a small dot in the space's colour;
/// otherwise, for as long as the tab is open, a fainter hollow ring, so a
/// tab an agent opened is always told from yours. Each ringed with the row's
/// ground so it reads on any icon.
struct AgentMark: View {
    @ObservedObject var tab: Tab
    @Environment(\.spaceTint) private var tint

    var body: some View {
        if tab.agentWorking {
            Circle()
                .fill(Palette.accent(tint))
                .frame(width: 6, height: 6)
                .padding(1.5)
                .background(Circle().fill(Palette.ground))
                .offset(x: 3, y: 3)
                .allowsHitTesting(false)
                .help("A coding agent is working in this tab")
                .transition(.opacity)
        } else if tab.agent {
            Circle()
                .strokeBorder(Palette.muted, lineWidth: 1)
                .frame(width: 5.5, height: 5.5)
                .padding(1.5)
                .background(Circle().fill(Palette.ground))
                .offset(x: 3, y: 3)
                .allowsHitTesting(false)
                .help("Opened by a coding agent")
        }
    }
}

/// File › Stop Agent: there while one is connected, and stopping every one
/// when there are several; each card's or pill's Stop is for its own.
struct StopAgentMenuItem: View {
    @ObservedObject private var agents = AgentControl.shared

    var body: some View {
        Button(agents.shownIn == nil ? "Stop Agent" : AgentWords.stop) {
            AgentControl.shared.stopSession()
        }
        .shortcut("file.stopAgent")
        .disabled(agents.shownIn == nil)
    }
}

/// What the line says.
enum AgentWords {
    @MainActor
    static func line(_ session: AgentSession) -> String {
        session.busy ? "\(session.client) is using Lun" : "\(session.client), idle"
    }

    /// Agents allowed besides the one named: File › Stop Agent stops them all.
    @MainActor
    static var others: Int {
        max(0, AgentControl.shared.sessions.filter { $0.consent.state == .allowed }.count - 1)
    }

    /// File › Stop Agent's title: the agent by name, or how many.
    @MainActor
    static var stop: String {
        let named = AgentControl.shared.session?.client ?? "Agent"
        return others > 0 ? "Stop \(others + 1) Agents" : "Stop \(named)"
    }

    /// Said for a few seconds once let in without asking.
    @MainActor
    static func admitted(_ session: AgentSession) -> String {
        "\(session.client) let in automatically"
    }

    /// In the strip, where there is room for one short line.
    @MainActor
    static func short(_ session: AgentSession) -> String {
        session.auto ? "\(line(session)) · Allowed automatically" : line(session)
    }
}

/// "Claude Code wants to use Search", Allow or Don't Allow.
struct AgentQuestion: View {
    @ObservedObject var session: AgentSession
    @ObservedObject private var agents = AgentControl.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("“\(session.client)” wants to use Lun")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // What it may use besides its own tabs, under More…: a
            // question with five controls was too much to answer at a
            // glance, and each has a default that suits most agents.
            if session.showsMore {
                // Ticked only by a fresh click on it, as Allow is pressed. The
                // spot is as tall as the box is to land on (Ticked), so every
                // click it gives under is one on the box.
                Ticked("Let it see my open tabs", on: Binding(
                    get: { session.wantsTabs },
                    set: { _ in AgentControl.shared.toggleTabs(event: NSApp.currentEvent) }))
                    .background(ClickSpot { AgentControl.shared.tabsBox = $0 }.padding(.vertical, -Self.reach))
                    .modifier(Kept())
                // Ticked to begin with: your tabs on localhost and other sites
                // on this Mac, read and used as its own are (DevServer).
                Ticked("Use my dev servers", on: Binding(
                    get: { session.wantsDevServers },
                    set: { _ in AgentControl.shared.toggleDevServers(event: NSApp.currentEvent) }))
                    .background(ClickSpot { AgentControl.shared.devBox = $0 }.padding(.vertical, -Self.reach))
                    .modifier(Kept())
                    .help("Your tabs on localhost, 127.0.0.1 and .test: it may read them, click and type in them, and read "
                        + "their console and requests, without your sign-ins. Never another site, and never closed.")
                // Off unless picked: a click on it opens the folder panel
                // (AgentFiles), another takes the folder back.
                Ticked(folderTitle, on: Binding(
                    get: { session.wantsFolder != nil },
                    set: { _ in AgentControl.shared.toggleFolder(event: NSApp.currentEvent) }))
                    .background(ClickSpot { AgentControl.shared.folderBox = $0 }.padding(.vertical, -Self.reach))
                    .modifier(Kept())
                    .help("Downloads in its own tabs are saved in that folder, and it may attach files from it to a page. "
                        + "Nothing outside it, and never in your tabs.")
                if let why = session.folderRefused {
                    Text("Not that folder: \(why).")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 23)
                }
                // Offered only for a program its signature names (AgentTrust);
                // otherwise, why not.
                if let why = session.noAlways {
                    Text("Can't be remembered: \(why).")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 23)
                } else {
                    Ticked("Always allow \(session.client)", on: Binding(
                        get: { session.wantsAlways },
                        set: { _ in AgentControl.shared.toggleAlways(event: NSApp.currentEvent) }))
                        .background(ClickSpot { AgentControl.shared.alwaysBox = $0 }.padding(.vertical, -Self.reach))
                        .modifier(Kept())
                        .help(alwaysHelp)
                }
            }
            // The two pills every other question has: the refusal was bare
            // words, with nothing under the pointer or the press.
            HStack(spacing: 8) {
                if !session.showsMore {
                    TextLink("More…") { session.showsMore = true }
                        .help(moreHelp)
                }
                Spacer(minLength: 8)
                // This one and every agent waiting its turn, and nobody new
                // for a few seconds: for a client that asks again each time
                // it is told no. With one asking, Don't Allow says the same.
                if agents.waiting >= 2 {
                    Pill("Don't Allow All", large: true) {
                        AgentControl.shared.answer(allow: false, all: true, event: NSApp.currentEvent)
                    }
                    .background(ClickSpot { AgentControl.shared.refuseAllButton = $0 })
                    .help("Refuse this agent and every one waiting to ask, and take no new ones for a few seconds.")
                }
                Pill("Don't Allow", large: true) { AgentControl.shared.answer(allow: false, event: NSApp.currentEvent) }
                    .background(ClickSpot { AgentControl.shared.refuseButton = $0 })
                Pill("Allow", filled: true, large: true) { AgentControl.shared.answer(allow: true, event: NSApp.currentEvent) }
                    .background(ClickSpot { AgentControl.shared.allowButton = $0 })
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
        .padding(16)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .padding(.horizontal, 16)
    }

    /// What More… holds, and what is chosen there now.
    private var moreHelp: String {
        "Its own tabs only, " + (session.wantsDevServers ? "and your dev servers" : "not your dev servers")
            + ". More: let it see your open tabs, give it a folder for files, or always allow it."
    }

    /// The folder picked, by name, or the offer to pick one.
    private var folderTitle: String {
        session.wantsFolder.map { "Save and attach files in “\($0.lastPathComponent)”" } ?? "Save and attach files in a folder…"
    }

    /// How far past its box a tick takes a click, over and under (Ticked).
    private static let reach: CGFloat = 4

    /// A box under the question's words, kept inside the card: the name in
    /// it is the agent's own word for itself, and may be long.
    private struct Kept: ViewModifier {
        func body(content: Content) -> some View {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .padding(.leading, 23)
        }
    }

    private var alwaysHelp: String {
        guard let launcher = session.launcher else { return "" }
        return "Next time, if it is started by \(launcher.name), signed by \(launcher.who), and calls itself “\(session.client)”, "
            + (session.wantsDevServers
                ? "it is let in without asking, with your dev servers, until it goes unused for 7 days. "
                : "it is let in without asking, for 30 days at most and 7 after it was last used, seeing only its own tabs. ")
            + "Stop shows as ever, and stopping it asks again next time. Forget it in Settings › About › Developer."
    }

    /// The name is the program's own word for itself; this is macOS's.
    private var detail: String {
        let browser = session.browser
        let space = browser.flatMap { $0.prefs.usesSpaces ? $0.space.name : nil }
        let profile = browser.flatMap { Profiles.shared.list.count > 1 ? Profiles.shared.profile($0.profileID).name : nil }
        return Self.detail(program: session.program, space: space, profile: profile)
    }

    /// Where it will work, said plainly: an agent names no place, so it
    /// works in the window that was in front, and that is easy to miss when
    /// Allow is clicked without reading which window asked (#1105). The
    /// space with spaces on, and the profile with more than one.
    static func detail(program: String, space: String?, profile: String?) -> String {
        let from = program.isEmpty ? "" : "From \(program) on this Mac. "
        let named = [space.flatMap { $0.isEmpty ? nil : "the “\($0)” space" },
                     profile.flatMap { $0.isEmpty ? nil : "the “\($0)” profile" }].compactMap { $0 }
        let place = named.isEmpty ? "" : ", in \(named.joined(separator: " of "))"
        return from + "It works in this window\(place), in tabs of its own while you watch, until you press Stop. "
            + "It never sees passwords, card numbers, private tabs or Settings."
    }
}

/// An AppKit view the size of the control it sits behind, so a click can be
/// checked to have landed on that control (AgentRules.isClick). It takes no
/// clicks itself.
private struct ClickSpot: NSViewRepresentable {
    let made: (NSView) -> Void

    final class Spot: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView {
        let view = Spot()
        made(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
