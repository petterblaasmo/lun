import SwiftUI

// What the window shows of a coding agent (AgentControl). When one
// connects, the question, rising from the foot of the window with the
// page's own questions, in the window it asked in only. Never anything over
// the page after that: while it is allowed, the tab it is working in wears
// a dot on its icon's corner (AgentMark), moving with it from tab to tab and
// gone once it is idle; its Stop is on a quiet row at the foot of the
// column, drawn as "Update ready" is, or behind a small pill at the far end
// of the strip when the tabs are across the top, or behind its mark in a
// column of icons: one for each agent allowed in the window, for as long as
// it is connected, idle or not; and File › Stop Agent, for every one. Not
// on the tab's row, where it covered the title.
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

/// Connected, in the chrome: a row at the foot of the column, drawn as
/// "Update ready" and what plays out of sight are (`.row`), a mark there
/// when the column is icons only (`.icon`), or a small pill at the far end
/// of the strip (`.door`). One for each agent allowed in the window, for as
/// long as it is connected: a dot lit while it works and hollow while it is
/// idle, its name, and its own pages under it; Stop, for that agent alone,
/// under the pointer. The pill and the mark open the same row in a popover,
/// so no single click on them disconnects anything. One that needs you says
/// so, on its row and on the row of the page it asks about (AgentNeeds).
struct AgentStatus: View {
    enum Style { case row, icon, door }
    @ObservedObject var browser: Browser
    let style: Style
    /// Between one agent's and the next's.
    var spacing: CGFloat = 2
    @ObservedObject private var agents = AgentControl.shared

    var body: some View {
        let shown = agents.shown(in: browser)
        if !shown.isEmpty {
            let faces = ForEach(shown) {
                AgentStatusFace(session: $0, style: style, prefs: browser.prefs, layout: browser.layout, here: browser.washSpace.id)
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

    /// A page's row under its agent: a tab's, a little lower.
    static let tabRow: CGFloat = 28
    /// Under the last of them, before what is next in the column.
    static let foot: CGFloat = 4
    /// Rows on a card before "Show all".
    static let most = 5
    /// Icons under the mark in a column of icons, before "+n".
    static let mostIcons = 3

    /// How many of `count` pages a card lists, and whether a row says
    /// "Show all" (or, all shown, "Show fewer").
    static func listed(_ count: Int, all: Bool) -> (rows: Int, more: Bool) {
        count <= most ? (count, false) : (all ? count : most, true)
    }

    /// The card's height in the column: one row, and its pages' rows.
    static func cardHeight(row: CGFloat, pages: Int = 0, all: Bool = false) -> CGFloat {
        let (rows, more) = listed(pages, all: all)
        return row + CGFloat(rows + (more ? 1 : 0)) * tabRow + (pages > 0 ? foot : 0)
    }

    /// Every card's in a window's column, each with the gap above the next.
    @MainActor
    static func cardsHeight(in browser: Browser, row: CGFloat, gap: CGFloat) -> CGFloat {
        AgentControl.shared.shown(in: browser).reduce(0) {
            if $1.elsewhere != nil { return $0 + tabRow + gap }
            return $0 + cardHeight(row: row, pages: $1.pagesHere.count + $1.yourTabs.count, all: $1.showsAllPages) + gap
        }
    }
}

private struct AgentStatusFace: View {
    @ObservedObject var session: AgentSession
    let style: AgentStatus.Style
    @ObservedObject var prefs: Preferences
    /// Its window's, for the height of a row in its column.
    let layout: TabLayout
    /// The space on screen: another one is drawn anew, as what is listed
    /// changes with it and nothing of the agent's does.
    let here: UUID
    @ObservedObject private var needs = AgentNeeds.shared
    @Environment(\.greys) private var greys
    @Environment(\.spaceTint) private var tint
    @State private var hovering = false
    /// The pill's or the mark's popover, with the row and Stop.
    @State private var open = false

    var body: some View {
        if session.consent.state == .allowed, let space = session.elsewhere {
            AgentElsewhere(name: session.name, space: space, state: needsYou ? .needsYou : session.busy ? .working : .idle, style: style) {
                [session] in session.browser?.goToSpace(space.id)
            }
            .contextMenu { Button("Stop \(session.name)") { [session] in AgentControl.shared.stop(session) } }
        } else if session.consent.state == .allowed {
            switch style {
            case .icon: icon
            case .row: AgentCard(session: session, row: layout.sideRow, title: prefs.sideTitle, here: here)
            case .door: pill
            }
        }
    }

    private var needsYou: Bool { needs.needs(session.id) }

    /// The row and its pages, Stop always shown: what the pill and the
    /// mark open.
    private var card: some View {
        AgentCard(session: session, row: 30, title: 13, here: here, popover: true) { open = false }
            .frame(width: 280)
            .padding(6)
            .environment(\.spaceTint, tint)
    }

    /// The strip's: the dot and the name, and the rest a click away.
    private var pill: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                AgentDot(lit: session.busy || needsYou, size: 6)
                Text(session.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    // Cut in the middle, so the number that tells it from
                    // another of the same name is never what goes.
                    .truncationMode(session.number > 1 ? .middle : .tail)
                    .frame(maxWidth: 140, alignment: .leading)
                    .foregroundStyle(hovering || open ? Palette.ink : Palette.soft)
                if needsYou { AgentNeedsBadge(size: 10) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(hovering || open ? greys.hover : .clear))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(Gives(to: 0.95))
        .focusable(false)
        .hovers($hovering)
        .background(ClickSpot { [session] in session.stopButton = $0 })
        .help(AgentWords.status(session, needs: needsYou) + ". Click for its pages and Stop.")
        .accessibilityLabel(AgentWords.status(session, needs: needsYou))
        .accessibilityHint("Shows its pages and Stop")
        .popover(isPresented: $open, arrowEdge: .bottom) { card }
        .animation(Motion.quick, value: hovering)
    }

    /// In a column of icons: the agent's mark, lit while it works, opening
    /// its row and Stop; its pages under it.
    private var icon: some View {
        VStack(spacing: 2) {
            Button { open.toggle() } label: {
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 13))
                    .foregroundStyle(session.busy || needsYou ? Palette.accent(tint) : hovering || open ? Palette.ink : Palette.muted)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(hovering || open ? greys.hover : .clear))
                    .overlay(alignment: .topTrailing) {
                        if needsYou { AgentNeedsBadge(size: 9).offset(x: -2, y: 3) }
                    }
                    // No room for its name here: the number alone, on the
                    // second of two agents of the same name.
                    .overlay(alignment: .bottomTrailing) {
                        if session.number > 1 {
                            Image(systemName: "\(session.number).circle.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Palette.muted)
                                .offset(x: -2, y: -3)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.92))
            .focusable(false)
            .hovers($hovering)
            .background(ClickSpot { [session] in session.stopButton = $0 })
            .help(AgentWords.status(session, needs: needsYou) + ". Click for its pages and Stop.")
            .accessibilityLabel(AgentWords.status(session, needs: needsYou))
            .accessibilityHint("Shows its pages and Stop")
            .popover(isPresented: $open, arrowEdge: prefs.sidePosition == .right ? .leading : .trailing) { card }
            icons
        }
    }

    /// Its pages under the mark, in a column of icons: three, then how
    /// many more. A click shows one.
    @ViewBuilder
    private var icons: some View {
        let pages = session.pagesHere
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
}

/// An agent's row and its pages: at the column's foot, and in the popover
/// from its pill or its mark. Rows of the column like the tabs over them,
/// on the same lines, with no box round them: the agent's name heads its
/// pages as a group's does its tabs. The dot, its name, what you should know (it
/// needs you; it was let in because you allowed it before), the last file
/// it saved as a small mark; and Stop under the pointer, or always in the
/// popover. VoiceOver reads the row as one, with Stop as its action.
struct AgentCard: View {
    @ObservedObject var session: AgentSession
    /// The row's height and its name's size, as the column's own rows.
    let row: CGFloat
    let title: CGFloat
    /// The space on screen, as in AgentStatusFace.
    var here: UUID?
    /// In a popover: Stop always shown, as there is nothing else to point at.
    var popover = false
    /// A page picked on it: the popover goes.
    var picked: () -> Void = {}
    @ObservedObject private var needs = AgentNeeds.shared
    @Environment(\.greys) private var greys
    @Environment(\.spaceTint) private var tint
    @State private var hovering = false

    private var needsYou: Bool { needs.needs(session.id) }

    var body: some View {
        let pages = session.pagesHere + session.yourTabs
        let (rows, more) = AgentStatus.listed(pages.count, all: session.showsAllPages)
        VStack(spacing: 0) {
            head
            if !pages.isEmpty {
                VStack(spacing: 0) {
                    ForEach(pages.prefix(rows)) { tab in
                        if session.own.contains(tab.id) {
                            AgentPageRow(tab: tab, client: session.name, need: needs.open(for: tab.id, of: session.id)) { [session] in
                                AgentControl.shared.look(at: tab, of: session)
                                picked()
                            }
                        } else {
                            AgentPageRow(tab: tab, client: session.name, need: needs.open(for: tab.id, of: session.id), yours: true) { [session] in
                                AgentControl.shared.go(to: tab, of: session)
                                picked()
                            }
                        }
                    }
                    if more { moreRow(pages.count) }
                }
                .padding(.bottom, popover ? 0 : AgentStatus.foot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .hovers($hovering)
        .animation(Motion.quick, value: hovering)
        .accessibilityElement(children: .contain)
    }

    private var head: some View {
        HStack(spacing: 8) {
            AgentDot(lit: session.busy || needsYou)
                .frame(width: AgentPageRow.icon)
            // What is said after the name goes first when the column is too
            // narrow for both; then the name is cut at its end.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    name
                    detail
                }
                name
            }
            Spacer(minLength: 0)
            if let file = session.files.last, !showsStop { saved(file) }
            if showsStop { stop.transition(.opacity) }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: row)
        .contentShape(Rectangle())
        .background(ClickSpot { [session, popover] in if !popover { session.stopButton = $0 } })
        .help(AgentWords.status(session, needs: needsYou) + (session.auto ? ". " + AgentWords.allowedHelp(session) : ""))
        .contextMenu {
            Button("Stop \(session.name)") { [session] in AgentControl.shared.stop(session) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentWords.status(session, needs: needsYou) + (session.auto ? ", allowed" : ""))
        .accessibilityAction(named: Text("Stop")) { [session] in AgentControl.shared.stop(session) }
    }

    private var showsStop: Bool { popover || hovering }

    private var name: some View {
        Text(session.name)
            .font(.system(size: title, weight: .medium))
            .lineLimit(1)
            .truncationMode(session.number > 1 ? .middle : .tail)
            .foregroundStyle(hovering || popover ? Palette.ink : Palette.soft)
    }

    /// Needs you, in the space's colour; or the space it works in, with more
    /// than one to tell apart; or "Allowed", for one let in
    /// without asking, said out loud for a few seconds and quietly after.
    @ViewBuilder private var detail: some View {
        if needsYou {
            Text("Needs you")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.accent(tint))
                .lineLimit(1)
                .fixedSize()
        } else if let place = session.place, !session.justAdmitted {
            // "in Personal" over what it left here, gone on over there.
            AgentPlace(space: place, said: session.away != nil)
        } else if session.auto {
            Text("Allowed")
                .font(.system(size: 12, weight: session.justAdmitted ? .medium : .regular))
                .foregroundStyle(session.justAdmitted ? Palette.ink : Palette.muted)
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// For that agent alone: the key in its help only while it is the one
    /// File › Stop Agent stops, as that key stops every agent there is.
    private var stop: some View {
        CardButton(title: "Stop", act: { [session] in AgentControl.shared.stop(session) })
            .shortcutHelp { [session] keys in
                let words = "Disconnect \(session.name)"
                return AgentWords.others == 0 ? keys.tip(words, "file.stopAgent") : words
            }
    }

    /// The last file it saved in its folder: a small mark, the name and
    /// size in its help, as a download of yours is in its list.
    private func saved(_ file: AgentFile) -> some View {
        let more = session.files.count > 1 ? ", and \(session.files.count - 1) more" : ""
        let state = file.failed ? "not saved" : file.done ? AgentFiles.size(file.bytes) : "saving…"
        let words = "\(file.name), \(state)\(more)"
        return Image(systemName: file.failed ? "exclamationmark.triangle" : file.done ? "doc" : "arrow.down.circle")
            .font(.system(size: 11))
            .foregroundStyle(Palette.muted)
            .frame(width: 18, height: 18)
            .help("Saved in its folder: \(words)")
            .accessibilityLabel("Saved in its folder: \(words)")
    }

    /// Past five pages: the rest, or back to five.
    private func moreRow(_ count: Int) -> some View {
        Button { [session] in AgentControl.shared.showAllPages(session, !session.showsAllPages) } label: {
            Text(session.showsAllPages ? "Show fewer" : "Show all \(count)")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .padding(.leading, 10 + AgentPageRow.icon + 8)
                .frame(maxWidth: .infinity, minHeight: AgentStatus.tabRow, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives(to: 0.97))
        .focusable(false)
    }
}

/// The space an agent works in: its icon, in its colour, and its name.
struct AgentPlace: View {
    let space: Space
    /// "in Work", after words it goes on from.
    var said = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: space.symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Palette.accent(space.tint))
            Text(said ? "in \(space.name)" : space.name)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("in \(space.name)")
    }
}

/// An agent at work in another of your spaces, seen from this one: a line,
/// "Claude Code in Work", never the card and its pages, which looked as if
/// they were here. A click goes there.
struct AgentElsewhere: View {
    enum State { case working, idle, needsYou, done }
    let name: String
    let space: Space
    let state: State
    let style: AgentStatus.Style
    let act: () -> Void
    @Environment(\.greys) private var greys
    @SwiftUI.State private var hovering = false

    private var words: String {
        switch state {
        case .working: "\(name) is working in \(space.name)"
        case .idle: "\(name) is idle in \(space.name)"
        case .needsYou: "\(name) needs you in \(space.name)"
        case .done: "\(name) is done in \(space.name)"
        }
    }

    @ViewBuilder private var mark: some View {
        if state == .done {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.muted)
        } else {
            AgentDot(lit: state != .idle, size: style == .door ? 6 : 7)
                .overlay { if state == .needsYou, style == .icon { AgentNeedsBadge(size: 12) } }
        }
    }

    var body: some View {
        Button(action: act) {
            switch style {
            case .row:
                HStack(spacing: 8) {
                    mark.frame(width: AgentPageRow.icon)
                    HStack(spacing: 5) {
                        Text(state == .needsYou ? "\(name) needs you" : name)
                            .font(.system(size: 12, weight: state == .needsYou ? .medium : .regular))
                            .foregroundStyle(hovering || state == .needsYou ? Palette.ink : Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            // Who it is, and that it needs you, before where.
                            .layoutPriority(1)
                        AgentPlace(space: space, said: state != .needsYou)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if hovering { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.muted) }
                }
                .padding(.leading, 10)
                .padding(.trailing, 8)
                .frame(height: AgentStatus.tabRow)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(hovering ? greys.hover : .clear))
                .contentShape(Rectangle())
            case .door:
                HStack(spacing: 5) {
                    mark
                    Text(name)
                        .font(.system(size: 12, weight: state == .needsYou ? .medium : .regular))
                        .foregroundStyle(hovering || state == .needsYou ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 140)
                    if state == .needsYou { AgentNeedsBadge(size: 10) }
                    AgentPlace(space: space, said: true).frame(maxWidth: 90)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(hovering ? greys.hover : .clear))
                .contentShape(Capsule())
                .fixedSize()
            case .icon:
                Image(systemName: space.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.accent(space.tint))
                    .frame(width: 28, height: 28)
                    .overlay(alignment: .topTrailing) { mark.scaleEffect(0.75).offset(x: -1, y: 3) }
                    .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(hovering ? greys.hover : .clear))
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(Gives(to: 0.97))
        .focusable(false)
        .hovers($hovering)
        .environment(\.spaceTint, space.tint)
        .animation(Motion.quick, value: hovering)
        .help("\(words). Click to go there.")
        .accessibilityLabel(words)
        .accessibilityHint("Goes to \(space.name)")
    }
}

/// An agent's state as a dot: lit in the space's colour while it works or
/// needs you, a hollow ring while it is idle.
struct AgentDot: View {
    let lit: Bool
    var size: CGFloat = 7
    @Environment(\.spaceTint) private var tint

    var body: some View {
        ZStack {
            if lit {
                Circle().fill(Palette.accent(tint))
            } else {
                Circle().strokeBorder(Palette.muted, lineWidth: 1.25)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "Needs you", as a mark: in the space's colour.
struct AgentNeedsBadge: View {
    var size: CGFloat = 12
    @Environment(\.spaceTint) private var tint

    var body: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .font(.system(size: size))
            .foregroundStyle(Palette.accent(tint))
            .accessibilityLabel("Needs you")
    }
}

/// One of an agent's own pages, on its card: its icon, with the dot while
/// the agent works in it, and its title; asked about, the ask's first line
/// instead, with a mark in the space's colour. A click shows it in your
/// window's stage, and while it is there its row is the one you are on, as
/// a tab's is. A tab of yours says so at its end, so that every title
/// starts on the one line. One you took over and left has Hand Back there,
/// as its agent waits for as long as you have it.
struct AgentPageRow: View {
    @ObservedObject var tab: Tab
    /// Whose page it is, as the window calls it (AgentSession.name).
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

    /// As wide as a tab's icon in the column.
    static let icon: CGFloat = 16

    /// What a page is called: its title, or failing that its address.
    @MainActor
    static func name(of tab: Tab) -> String {
        let title = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return tab.address?.host() ?? tab.address?.absoluteString ?? "New page"
    }

    private var line: String {
        guard let need else { return Self.name(of: tab) }
        if need.kind == .submit, let question = asks.question(for: tab) { return question.short }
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
                    Mark(icon: tab.icon, letter: tab.monogram, size: Self.icon, globe: true)
                        .overlay(alignment: .bottomTrailing) { if !yours, tab.agentWorking, !held { AgentMark(tab: tab) } }
                    Text(line)
                        .font(.system(size: 13, weight: need == nil && !lit ? .regular : .medium))
                        .foregroundStyle(need != nil || hovering || lit ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if yours, need == nil {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .accessibilityLabel("Your tab")
                    }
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
                .padding(.leading, 10)
                .padding(.trailing, need?.kind == .submit || left ? 4 : 10)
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
                    Button("Don’t Submit") { AgentAsk.shared.deny(tab) }
                } label: { badge }
                    // A borderless menu drew the mark in ink, not its colour.
                    .menuStyle(.button)
                    // Plain: its menu comes up on the press itself, with nothing to give.
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.trailing, 10)
                    .help("Submit? " + (asks.question(for: tab)?.said ?? need.text))
            } else if left {
                Button("Hand Back") { AgentWatch.shared.press(tab.id, take: false) }
                    .buttonStyle(Gives(to: 0.97))
                    .focusable(false)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(greys.accent(tint))
                    .fixedSize()
                    .padding(.trailing, 10)
                    .help("You have this page; \(client) waits until you hand it back")
            }
        }
        .background {
            if lit {
                LiveGround()
            } else if hovering {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(greys.hover)
            }
        }
        .hovers($hovering)
        .help(tip)
    }

    /// On your stage now.
    private var lit: Bool { lab.hosted === tab }
    /// Yours, and not in front: nothing else says that its agent waits.
    private var left: Bool { !lit && held }
    private var held: Bool { AgentWatch.shared.held(tab.id) }

    private var badge: some View { AgentNeedsBadge() }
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

    /// What the dot or the ring says of a tab, in its tooltip and to
    /// VoiceOver (TabSpoken); nil for one no agent has to do with.
    static func words(_ tab: Tab) -> String? {
        if tab.agentWorking { return "\(AgentControl.shared.name(on: tab) ?? "A coding agent") is working in this tab" }
        if tab.agent { return "Opened by \(AgentControl.shared.name(on: tab) ?? "a coding agent")" }
        return nil
    }

    var body: some View {
        if tab.agentWorking {
            Circle()
                .fill(Palette.accent(tint))
                .frame(width: 6, height: 6)
                .padding(1.5)
                .background(Circle().fill(Palette.ground))
                .offset(x: 3, y: 3)
                .allowsHitTesting(false)
                .help(Self.words(tab) ?? "")
                .transition(.opacity)
        } else if tab.agent {
            Circle()
                .strokeBorder(Palette.muted, lineWidth: 1)
                .frame(width: 5.5, height: 5.5)
                .padding(1.5)
                .background(Circle().fill(Palette.ground))
                .offset(x: 3, y: 3)
                .allowsHitTesting(false)
                .help(Self.words(tab) ?? "")
        }
    }
}

/// File › Stop Agent: there only while one is let in, and stopping every
/// one let in when there are several; each card's or pill's Stop is for its
/// own. A question still up is answered in the question, not here.
struct StopAgentMenuItem: View {
    @ObservedObject private var agents = AgentControl.shared

    var body: some View {
        if agents.shownIn != nil {
            Button(AgentWords.stop) {
                AgentControl.shared.stopSession()
            }
            .shortcut("file.stopAgent")
        }
    }
}

/// What is said of an agent in the chrome.
enum AgentWords {
    /// Its row's, for its help and VoiceOver: "Claude Code is working".
    @MainActor
    static func status(_ session: AgentSession, needs: Bool = false) -> String {
        needs ? "\(session.name) needs you" : session.busy ? "\(session.name) is working" : "\(session.name) is idle"
    }

    /// Agents let in besides the one named: File › Stop Agent stops them all.
    @MainActor
    static var others: Int {
        max(0, AgentControl.shared.sessions.filter { $0.consent.state == .allowed }.count - 1)
    }

    /// File › Stop Agent's title: the one let in by name, or all of them;
    /// with none, as Settings › Shortcuts lists it.
    @MainActor
    static var stop: String {
        let allowed = AgentControl.shared.sessions.filter { $0.consent.state == .allowed }
        switch allowed.count {
        case 0: return "Stop Agent"
        case 1: return "Stop \(allowed[0].name)"
        default: return "Stop All Agents"
        }
    }

    /// "Allowed": what one let in without asking is called everywhere.
    @MainActor
    static func allowedHelp(_ session: AgentSession) -> String {
        "Allowed: you chose Always Allow, so Lun lets it in without asking. Remove it in Settings, under Coding agents."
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
                    Text("“\(session.name)” wants to use Lun")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    // Always Allow is remembered (AgentTrust); when it can't
                    // be, or only by where the program is, said before it is
                    // pressed, with why behind it.
                    // Off and only listening: Allow turns it on (dormant).
                    if agents.dormant {
                        Text(Self.turnsOn)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let why = session.notRemembered {
                        Text(Self.askedAgain)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .help("Not remembered: \(why).")
                    } else if session.knownByPlace {
                        Text(Self.byPlace(session.launcher?.name ?? ""))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(session.launcher?.path ?? "")
                    }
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
                // Off until ticked: your tabs on localhost and other sites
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
                    // Ticked from the click on, while its panel comes up.
                    get: { session.wantsFolder != nil || session.choosingFolder },
                    set: { _ in AgentControl.shared.toggleFolder(event: NSApp.currentEvent) }))
                    .background(ClickSpot { AgentControl.shared.folderBox = $0 }.padding(.vertical, -Self.reach))
                    .modifier(Kept())
                    .help("Downloads in its own tabs are saved in that folder, and it may attach files from it to a page. "
                        + "Nothing outside it, and never in your tabs. Without one, they go in Lun Agents in your downloads.")
                if let why = session.folderRefused {
                    Text("Not that folder: \(why).")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 23)
                }
            }
            // What is there only now and then, on a line of its own: beside
            // three answers there is no room for it.
            if agents.waiting >= 2 || agents.refused.contains(session.client) {
                HStack(spacing: 14) {
                    // Said Don't Allow to before: the way to stop being asked.
                    // Only opens Settings, so a click needn't be checked.
                    if agents.refused.contains(session.client), agents.dormant {
                        // Off already: the way to stop being asked is to stop
                        // listening, not a setting that is off.
                        TextLink("Stop Asking") { AgentControl.shared.stopAsking() }
                            .background(ClickSpot { AgentControl.shared.turnOffLink = $0 })
                            .help("No agent can ask to use Lun until you turn on Let coding agents use Lun in Settings.")
                    } else if agents.refused.contains(session.client), let browser = session.browser {
                        TextLink("Turn Off Coding Agents…") { browser.showSetting("agents") }
                            .background(ClickSpot { AgentControl.shared.turnOffLink = $0 })
                            .help("Opens Settings at Let coding agents use Lun. Off, no agent can ask until you turn it on again.")
                    }
                    // This one and every agent waiting its turn, and nobody new
                    // for a few seconds: for a client that asks again each time
                    // it is told no. With one asking, Don't Allow says the same.
                    if agents.waiting >= 2 {
                        TextLink("Don't Allow All") {
                            AgentControl.shared.answer(allow: false, all: true, event: NSApp.currentEvent)
                        }
                        .background(ClickSpot { AgentControl.shared.refuseAllButton = $0 })
                        .help("Refuse this agent and every one waiting to ask, and take no new ones for a few seconds.")
                    }
                }
                .padding(.leading, 23)
            }
            // The pills every other question has: the refusal was bare
            // words, with nothing under the pointer or the press.
            HStack(spacing: 8) {
                if !session.showsMore {
                    TextLink("More…") { session.showsMore = true }
                        .help(moreHelp)
                }
                Spacer(minLength: 8)
                Pill("Don't Allow", large: true) { AgentControl.shared.answer(allow: false, event: NSApp.currentEvent) }
                    .background(ClickSpot { AgentControl.shared.refuseButton = $0 })
                let keeps = session.notRemembered == nil
                Pill("Allow Once", filled: !keeps, large: true) { AgentControl.shared.answer(allow: true, event: NSApp.currentEvent) }
                    .background(ClickSpot { AgentControl.shared.allowButton = $0 })
                    .help("For this chat, until it ends or you press Stop.")
                if keeps {
                    Pill("Always Allow", filled: true, large: true) {
                        AgentControl.shared.answer(allow: true, always: true, event: NSApp.currentEvent)
                    }
                    .background(ClickSpot { AgentControl.shared.alwaysButton = $0 })
                    .help("Every chat of \(session.name) started by \(session.launcher?.name ?? "this program"), until you forget it in "
                        + "Settings › General › Coding agents.")
                }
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
            + ". More: let it see your open tabs, use your dev servers, or give it a folder for files."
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

    /// Under the words when Always Allow knows the program by its place alone.
    static func byPlace(_ name: String) -> String {
        "Lun can't check \(name.isEmpty ? "the program" : name)’s signature, so Always Allow knows it only by where it is on this Mac."
    }

    /// Under the words when it can't be remembered.
    static let askedAgain = "Lun can't remember this agent, so it will ask again next time."
    static let turnsOn = "Allowing it turns on Let coding agents use Lun, in Settings › General."

    /// The name is the program's own word for itself; this is macOS's.
    private var detail: String {
        let browser = session.browser
        let space = browser.flatMap { $0.prefs.usesSpaces ? $0.space.name : nil }
        let profile = browser.flatMap { Profiles.shared.list.count > 1 ? Profiles.shared.profile($0.profileID).name : nil }
        return Self.detail(program: session.program, space: space, profile: profile)
    }

    /// Where it will work, said plainly: an agent names no place, so its
    /// tabs are listed in the window that was in front, and that is easy to
    /// miss when Allow is clicked without reading which window asked
    /// (#1105). Its tabs are out of sight, under its card, until you click
    /// one to watch it. The space with spaces on, and the profile with more
    /// than one.
    static func detail(program: String, space: String?, profile: String?) -> String {
        let from = program.isEmpty ? "" : "From \(program) on this Mac. "
        let named = [space.flatMap { $0.isEmpty ? nil : "the “\($0)” space" },
                     profile.flatMap { $0.isEmpty ? nil : "the “\($0)” profile" }].compactMap { $0 }
        let place = named.isEmpty ? "" : ", in \(named.joined(separator: " of "))"
        return from + "It uses tabs of its own, listed in this window\(place). "
            + "It can sign in with your saved passwords, but never sees them, card numbers, private tabs or Settings."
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
