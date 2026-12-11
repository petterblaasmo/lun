import SwiftUI

// The agent's line under a tab of yours it works in: a tab on one of your
// dev servers ("Use my dev servers"), which is yours and stays in your
// rows, so it has no row under the agent's card to say what goes on in it.
// One slim line, in the window's own colours with a wash of the space's:
// which agent, what it is doing in plain words ("Clicking “Sign in”"), and
// Stop. Asked before it submits a form here (AgentAsk), the question and
// its two answers instead, as large as any question's. The stage makes the
// page that much shorter (PaneStage), as it does for Developer Mode's
// line, so nothing of the page is under it.

struct AgentYourLine: View {
    static let height: CGFloat = 30

    @ObservedObject var tab: Tab
    @ObservedObject var session: AgentSession
    /// A hairline over it; not right under a page, which has its own (DevFoot).
    var ruled = true
    @ObservedObject private var ask = AgentAsk.shared
    @Environment(\.spaceTint) private var tint

    var body: some View {
        let question = ask.question(for: tab)
        HStack(spacing: 8) {
            AgentDot(lit: session.busy || question != nil)
                .frame(width: 14)
            Text(session.client)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .fixedSize()
            if let question {
                (Text("Submit? ").fontWeight(.semibold) + Text(question.what))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                Pill("Don’t") { ask.deny(tab) }
                    .help("Tell \(session.client) not to")
                Pill("Submit", filled: true) { ask.allow(tab) }
                    .help("Let \(session.client) press it")
            } else {
                Text(status)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                CardButton(title: "Stop", act: { [session] in AgentControl.shared.stop(session) })
                    .help("Disconnect \(session.client)")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Palette.ground
                Self.wash(tint, asking: question != nil)
            }
        }
        .overlay(alignment: .top) { if ruled { Palette.hairline.frame(height: 1) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question == nil ? "\(session.client), \(status)" : "\(session.client) asks before submitting")
    }

    /// The space's colour over the window's: faint, and stronger while it
    /// asks.
    static func wash(_ tint: Color?, asking: Bool) -> Color {
        Palette.accent(tint).opacity(asking ? 0.16 : 0.08)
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
