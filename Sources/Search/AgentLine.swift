import AppKit
import SwiftUI

// The agent line: under a tab of your window a coding agent works in (a
// live tab: open_tab with live, signed in as you), in the Agent Lab's dark
// look, as Developer Mode's status line is (DevStatus.swift). The Lab shows
// an agent's headless pages with their steps beside them; a tab of yours
// had only its dot, so what the agent did there could not be followed.
//
// The line says which agent, what it is doing now (or that it is working
// in another of its tabs, or waiting), and how many steps it has taken;
// Steps opens a panel over it with all of them, as the Lab lists them, and
// Copy All; the hand is Ask before submitting on the tab's site
// (AgentAsk); the eye is Watching (AgentFollow), the split beside it Watch
// Beside (AgentBeside); Stop stops that agent. The
// stage makes the page that much shorter (PaneStage), as it does for the
// status line, so nothing of the page is under it.

/// Which tabs have their steps panel open. For the session only.
@MainActor
final class AgentLines: ObservableObject {
    static let shared = AgentLines()

    @Published private(set) var panels: Set<Tab.ID> = []

    func panel(for tab: Tab) -> Bool { panels.contains(tab.id) }

    func show(_ open: Bool, for tab: Tab) {
        if open { panels.insert(tab.id) } else { panels.remove(tab.id) }
    }

    /// What the stage takes from a tab's page for the line and its panel,
    /// while an agent works in it.
    static func room(_ tab: Tab) -> CGFloat {
        guard AgentControl.shared.lined.contains(tab.id) else { return 0 }
        return AgentLine.height + (shared.panel(for: tab) ? DevPanel.height : 0)
    }
}

/// The line itself: the agent, what it does now, its steps, Stop.
struct AgentLine: View {
    static let height: CGFloat = 28

    @ObservedObject var tab: Tab
    @ObservedObject var session: AgentSession
    @ObservedObject private var lines = AgentLines.shared
    @ObservedObject private var ask = AgentAsk.shared

    var body: some View {
        let question = ask.question(for: tab)
        HStack(spacing: 12) {
            AgentLineChip(name: session.client.isEmpty ? "Agent" : session.client, busy: session.busy)
            if let question {
                // Asked before it sends a form here (AgentAsk).
                (Text("Submit? ").fontWeight(.semibold) + Text("\(question.what)"))
                    .font(.system(size: 12))
                    .foregroundStyle(LabColours.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: 0)
                DevTextButton(title: "Submit") { ask.allow(tab) }
                    .help("Let \(name) press it")
                    .fixedSize()
                DevTextButton(title: "Don't") { ask.deny(tab) }
                    .help("Tell \(name) not to")
                    .fixedSize()
            } else {
                Text(now)
                    .font(.system(size: 12))
                    .foregroundStyle(LabColours.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: 0)
            }
            askButton
            stepsButton
            DevIconButton(symbol: session.watching ? "eye.fill" : "eye",
                          help: session.watching ? "Stop following the agent" : "Follow the agent to its tabs when you're not using Lun",
                          on: session.watching) {
                AgentControl.shared.watch(session, !session.watching)
            }
            .fixedSize()
            // Watch Beside: its tab beside yours (AgentBeside), with Split
            // View on.
            if session.browser?.prefs.splitView == true {
                DevIconButton(symbol: "rectangle.split.2x1", help: session.beside
                                  ? "Stop showing the agent's tab beside yours"
                                  : "Show the agent's tab beside the one you're on",
                              on: session.beside) {
                    AgentControl.shared.showBeside(session, !session.beside)
                }
                .fixedSize()
            }
            DevIconButton(symbol: "stop.fill", help: "Stop \(session.client.isEmpty ? "the agent" : session.client)") {
                AgentControl.shared.stop(session)
            }
            .fixedSize()
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(LabColours.muted)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                LabColours.raised
                if question != nil { LabColours.agent.opacity(0.28) }
            }
        }
        .overlay(alignment: .top) { LabColours.line.frame(height: 1) }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question == nil ? "Coding agent" : "Coding agent asks before submitting")
    }

    private var name: String { session.client.isEmpty ? "the agent" : session.client }

    /// The hand: ask before it submits on this tab's site, or stop asking.
    @ViewBuilder
    private var askButton: some View {
        if let site = AgentAsk.site(tab.address) {
            let on = ask.sites.contains(site)
            DevIconButton(symbol: on ? "hand.raised.fill" : "hand.raised",
                          help: on ? "Stop asking before agents submit on \(site)" : "Ask before agents submit on \(site)",
                          on: on) {
                ask.set(!on, for: site)
            }
            .fixedSize()
        }
    }

    /// What it is doing now, in this tab or another of its own; or that it
    /// is waiting for its next request.
    private var now: String {
        guard let last = session.steps.all.last else { return "Starting…" }
        if last.done && !session.busy { return "Waiting" }
        if let at = last.tab, at != tab.id { return last.done ? "Last worked in another tab" : "Working in another tab" }
        return last.target.isEmpty ? last.verb : "\(last.verb) \(last.target)"
    }

    private var stepsButton: some View {
        let open = lines.panel(for: tab)
        let count = session.steps.all.count
        return Button { lines.show(!open, for: tab) } label: {
            Text(verbatim: count == 1 ? "1 step" : "\(count) steps")
                .foregroundStyle(open ? LabColours.text : LabColours.muted)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(open ? LabColours.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .fixedSize()
        .help(open ? "Close the steps" : "Show the steps")
    }
}

/// The agent's name on the line, with a dot that is lit while it works.
struct AgentLineChip: View {
    let name: String
    let busy: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(busy ? LabColours.agent : LabColours.muted)
                .frame(width: 6, height: 6)
            Text(name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(LabColours.text)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LabColours.agent.opacity(0.3)))
        .fixedSize()
        .accessibilityLabel(busy ? "\(name), working" : name)
    }
}

/// The steps over the line: all the agent's, in every tab of its own, as
/// the Lab lists them; Copy All and ×.
struct AgentStepsPanel: View {
    @ObservedObject var tab: Tab
    @ObservedObject var session: AgentSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Steps")
                    .foregroundStyle(LabColours.text)
                Spacer(minLength: 0)
                if !session.steps.all.isEmpty {
                    DevTextButton(title: "Copy All") { Self.copy(session.steps.text) }
                }
                DevIconButton(symbol: "xmark", help: "Close") { AgentLines.shared.show(false, for: tab) }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay(alignment: .bottom) { LabColours.line.frame(height: 1) }
            LabStepsColumn(steps: session.steps)
                .padding(.top, 4)
        }
        .background(LabColours.raised)
        .overlay(alignment: .top) { LabColours.line.frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
