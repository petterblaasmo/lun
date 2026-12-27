import SwiftUI

// The agent in the line under a tab of yours it works in: a tab on one of
// your dev servers ("Use my dev servers"), which is yours and stays in your
// rows, so it has no row under the agent's card to say what goes on in it.
// Which agent, with its Stop, and what it is doing in plain words ("Clicking
// “Sign in”"), at the start of the line Developer Mode has there (DevFoot),
// where the site's address is otherwise: the page keeps its height as an
// agent comes and goes. Asked before it submits a form here (AgentAsk), the
// question is the card's at the window's foot (AgentSubmitQuestion), and
// the line says it waits; with the card up for the other page of a split,
// the question and its two answers are here instead.

struct AgentYourLine: View {
    @ObservedObject var tab: Tab
    @ObservedObject var session: AgentSession
    /// The question's answers are here (DevStatusLine.answers).
    var answers = false
    @ObservedObject private var ask = AgentAsk.shared
    @Environment(\.greys) private var greys

    var body: some View {
        let question = ask.question(for: tab)
        HStack(spacing: 8) {
            AgentChip(name: session.name, lit: session.busy || question != nil) { [session] in
                AgentControl.shared.stop(session)
            }
            if let question, answers {
                (Text("Submit? ").fontWeight(.medium) + Text(question.what))
                    .foregroundStyle(greys.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(question.said)
                Spacer(minLength: 8)
                Pill("Don’t") { ask.deny(tab) }
                    .help("Tell \(session.name) not to")
                Pill("Submit", filled: true) { ask.allow(tab) }
                    .help("Let \(session.name) press it")
            } else {
                let status = question == nil ? status : "Waiting for you"
                Text(status)
                    .foregroundStyle(greys.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // One step gives way to the next, rather than jumping.
                    .contentTransition(.opacity)
                    .animation(Motion.quick, value: status)
            }
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question == nil ? "\(session.name), \(status)" : "\(session.name) asks before submitting")
    }

    /// What it is doing in this tab, said for people; or what it did here
    /// last while it works elsewhere; or that it is idle.
    private var status: String {
        let here = session.steps.all.last { $0.tab == tab.id }
        if let here, !here.done { return AgentPhrases.doing(here) }
        guard session.busy else { return "Idle" }
        return here.map(AgentPhrases.did) ?? "Working"
    }
}

/// An agent by name, with its dot and its Stop: in the line under your tab
/// (AgentYourLine) and in the bar over a page of its own (AgentWatchBar).
/// In the space's colour while it works, a quiet grey while it is idle.
/// Stop stays put beside the name, whatever is said after it.
struct AgentChip: View {
    let name: String
    let lit: Bool
    /// Nil for one with nothing left to stop.
    var stop: (() -> Void)?
    @Environment(\.greys) private var greys
    @Environment(\.spaceTint) private var tint

    static let height: CGFloat = 22

    var body: some View {
        HStack(spacing: 6) {
            AgentDot(lit: lit)
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(greys.ink)
                .lineLimit(1)
                .fixedSize()
            if let stop {
                IconButton("stop.fill", label: "Stop \(name)", glyph: 7.5, weight: .regular, size: 16, hit: 22, round: true,
                           tint: greys.muted, tip: "", action: stop)
                    // The key only while this is the one agent, as it stops
                    // every one there is.
                    .shortcutHelp { [name] keys in
                        let words = "Disconnect \(name)"
                        return AgentWords.others == 0 ? keys.tip(words, "file.stopAgent") : words
                    }
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, stop == nil ? 10 : 4)
        .frame(height: Self.height)
        .background(Capsule().fill(lit ? greys.accent(tint).opacity(0.16) : greys.wash))
        .animation(Motion.quick, value: lit)
    }
}
