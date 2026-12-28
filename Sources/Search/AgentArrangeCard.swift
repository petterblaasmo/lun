import SwiftUI

// A coding agent's plan for your tabs (AgentArrange), as a card at the
// window's foot, where its other questions come up: each group with its
// colour and the tabs it gets, the tabs with a new name, and the ones that go
// into Archived Tabs. Tabs are shown as the column shows them, by Lun's own
// icon and title for each; the names the agent made up stand in quotation
// marks. A tab you have come to use since says that it stays.

/// The plan put to you by an agent that works in this window, while you are
/// in the space it is about.
struct AgentArrangeQuestion: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var arrange = AgentArrange.shared

    var body: some View {
        let question = arrange.pending(in: browser)
        Group {
            if let question {
                AgentArrangeCard(browser: browser, question: question)
                    .environment(\.spaceTint, browser.washSpace.tint)
                    .padding(.horizontal, 16)
                    .transition(.bar(.bottom))
            }
        }
        .animation(Motion.settle, value: question.map(ObjectIdentifier.init))
    }
}

struct AgentArrangeCard: View {
    @ObservedObject var browser: Browser
    let question: AgentArrange.Question
    /// Says when the agent stops waiting, or waits again.
    @ObservedObject private var arrange = AgentArrange.shared
    /// Not pressed by a click already on its way to the page as it came up.
    @State private var ready = false

    static let width: CGFloat = 400
    /// A longer plan scrolls in the card.
    static let tallest: CGFloat = 400
    /// Above the plan's first line and below its last.
    private static let rim: CGFloat = 7

    /// One line of the plan. Every one keeps to a single line of text, so
    /// how tall the plan is is known without laying it out.
    private enum PlanLine {
        case group(AgentPlanSettled.Group, colour: Int)
        case heading(String)
        case tab(Tab, stays: String?)
        case rename(Tab, String, stays: String?)
        case note(String)
        case gap

        var height: CGFloat {
            switch self {
            case .group, .heading, .tab, .rename: return 22
            case .note: return 20
            case .gap: return 10
            }
        }
    }

    private var lines: [PlanLine] {
        let tabs = Dictionary(browser.tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let work = question.work
        func tab(_ page: String) -> Tab? { question.handles[page].flatMap { tabs[$0] } }
        func stays(_ tab: Tab) -> String? { arrange.stays(tab, question.session, browser) }
        var out: [PlanLine] = []
        for group in work.groups {
            let now = browser.tabGroups.first { $0.id == group.id }?.colour
            out.append(.group(group, colour: group.colour ?? now ?? 0))
            out += group.tabs.compactMap(tab).map { PlanLine.tab($0, stays: stays($0)) }
            out.append(.gap)
        }
        let gone = browser.groupsEmptied(by: work, handles: question.handles)
        if !gone.isEmpty {
            out.append(.note(gone.count == 1 ? "The group \(gone[0]) goes: no tab is left in it" : "\(gone.count) groups go: no tab is left in them"))
            out.append(.gap)
        }
        if !work.rename.isEmpty {
            out.append(.heading(work.rename.count == 1 ? "A new name" : "New names"))
            out += work.rename.compactMap { entry in tab(entry.page).map { PlanLine.rename($0, entry.name, stays: stays($0)) } }
            out.append(.gap)
        }
        if !work.archive.isEmpty {
            out.append(.heading("Into Archived Tabs"))
            out += work.archive.compactMap(tab).map { PlanLine.tab($0, stays: stays($0) ?? browser.notArchived($0)) }
            out.append(.note("You find \(work.archive.count == 1 ? "it" : "them") in History › Archived Tabs"))
            out.append(.gap)
        }
        return Array(out.dropLast())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    AgentDot(lit: true)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                    Text(question.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(question.short)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 15)
            }
            plan
            if !question.waiting {
                Text(AgentArrange.Question.stopped)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text("⌘Z puts it all back")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Pill("Don’t Arrange", large: true) { arrange.deny(question) }
                Pill("Arrange", filled: true, large: true) { arrange.allow(question) }
            }
            .allowsHitTesting(ready)
        }
        .padding(14)
        .frame(maxWidth: Self.width, alignment: .leading)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.float, style: .continuous))
        .task(id: ObjectIdentifier(question)) {
            ready = false
            try? await Task.sleep(for: .milliseconds(400))
            ready = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question.title)
    }

    /// How tall the plan is drawn, from how tall its lines are. A longer one
    /// ends halfway down a line, which says that there is more below.
    static func height(_ lines: [CGFloat]) -> CGFloat {
        let whole = lines.reduce(2 * rim, +)
        guard whole > tallest else { return whole }
        var top = rim, cut = tallest
        for line in lines {
            let half = top + line / 2
            guard half <= tallest else { break }
            // A gap cut in two says nothing.
            if line > 10 { cut = half }
            top += line
        }
        return cut
    }

    private var plan: some View {
        let lines = self.lines
        let tall = Self.height(lines.map(\.height))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    row(line).frame(height: line.height)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Self.rim)
        }
        // A short window takes from it before the buttons.
        .frame(minHeight: min(tall, 80), maxHeight: tall)
        .scrollBounceBehavior(.basedOnSize)
        .font(.system(size: 12))
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Palette.fill))
        .clipShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
    }

    @ViewBuilder
    private func row(_ line: PlanLine) -> some View {
        switch line {
        case .group(let group, let colour):
            HStack(spacing: 8) {
                ZStack {
                    if colour > 0, Spaces.colours.indices.contains(colour) {
                        Circle().fill(Spaces.colours[colour])
                    } else {
                        Circle().strokeBorder(Palette.muted, lineWidth: 1.25)
                    }
                }
                .frame(width: 8, height: 8)
                .frame(width: 14)
                Text(group.id == nil ? "“\(group.name)”" : group.name)
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(group.id == nil ? "New group" : group.tabs.isEmpty ? "New colour" : "Your group")
                    .foregroundStyle(Palette.muted)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(said(group, colour))
            .accessibilityAddTraits(.isHeader)
        case .heading(let text):
            Text(text)
                .fontWeight(.medium)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
        case .tab(let tab, let stays):
            HStack(spacing: 8) {
                mark(tab)
                title(tab)
                    .foregroundStyle(stays == nil ? Palette.ink : Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let stays { why(stays) }
            }
            .help(name(tab))
            .accessibilityElement(children: .combine)
        case .rename(let tab, let new, let stays):
            HStack(spacing: 8) {
                mark(tab)
                title(tab).foregroundStyle(Palette.muted)
                if let stays {
                    Spacer(minLength: 0)
                    why(stays)
                } else {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                    // Read whole before the old one is.
                    Text("“\(new)”")
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            .help("\(name(tab)) → “\(new)”")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stays.map { "\(name(tab)) stays as it is: \($0)" } ?? "\(name(tab)), renamed to \(new)")
        case .note(let text):
            Text(text)
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
        case .gap:
            Color.clear
        }
    }

    private func mark(_ tab: Tab) -> some View {
        let icons = browser.prefs.glyph == .icons
        return Mark(icon: icons ? tab.icon : nil, letter: tab.monogram, size: 14, globe: icons)
            .accessibilityHidden(true)
    }

    private func title(_ tab: Tab) -> some View {
        Text(name(tab))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private func why(_ reason: String) -> some View {
        Text("Stays: \(reason)")
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
            .fixedSize()
    }

    /// Lun's own title for it, as its row has: a page's words, on one line.
    private func name(_ tab: Tab) -> String {
        let name = AgentPlan.clean(tab.label, longest: 200)
        return name.isEmpty ? "New Tab" : name
    }

    private func said(_ group: AgentPlanSettled.Group, _ colour: Int) -> String {
        let shade = colour > 0 && Spaces.colourNames.indices.contains(colour) ? ", \(Spaces.colourNames[colour].lowercased())" : ""
        let count = group.tabs.count == 1 ? "1 tab" : "\(group.tabs.count) tabs"
        return "\(group.id == nil ? "New group" : "Your group") \(group.name)\(shade), gets \(count)"
    }
}

extension Browser {
    /// The names of your groups that a plan leaves with no tab: they go, as a
    /// group does when its last tab is moved out by hand.
    func groupsEmptied(by work: AgentPlanSettled, handles: [String: Tab.ID]) -> [String] {
        let going = Set((work.groups.flatMap(\.tabs) + work.archive).compactMap { handles[$0] })
        let kept = Set(work.groups.compactMap(\.id))
        let left = Set(tabs.filter { !going.contains($0.id) }.compactMap(group(of:)))
        let had = Set(tabs.compactMap(group(of:)))
        return tabGroups.filter { group in
            let inside = Set(GroupTree.subtree(of: group.id, in: tabGroups))
            return !inside.isDisjoint(with: had) && inside.isDisjoint(with: left) && inside.isDisjoint(with: kept)
        }.map(\.name)
    }
}
