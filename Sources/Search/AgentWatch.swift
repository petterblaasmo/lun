import AppKit
import SwiftUI
import WebKit

// Watching an agent's tab, and taking it over: a page of an agent's own
// you pick under its card shows in your window's stage (AgentLab), where
// you watch what it does — nothing you do there reaches the page — until
// you press Take Over. The agent may ask you to (a sign-in, a two-factor
// step, a CAPTCHA, with show_tab's take_over), but only offers: the page is
// never handed to you without your press. Taken over for you, it left the
// agent refused and you holding a page you never chose to. Pressed, the
// page is yours to use, and the
// agent is refused everything on that tab, reading included, until you
// press Hand Back. Going back to a tab of yours hands nothing back. Whatever
// you did stays in the tab's store: signed in to a profile
// (AgentProfiles), it stays signed in for the next connection too.
//
// It never takes your focus: show_tab puts nothing in your window. What it
// asks is a need of yours (AgentNeeds), marked on the page's row under the
// agent's card and said in a notification if you are away; the page shows
// once you pick it there or in the notification.

@MainActor
final class AgentWatch {
    static let shared = AgentWatch()

    final class Watch {
        let tab: Tab
        let client: String
        var ask: String?
        var held = false
        /// The agent asked you to take it over (take_over), not yet pressed.
        var offered = false
        var handedBack = 0

        init(tab: Tab, client: String) {
            self.tab = tab
            self.client = client
        }
    }

    /// Over the page while it is only watched: every click, key and scroll
    /// stops here.
    final class Cover: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { isHidden ? nil : (frame.contains(point) ? self : nil) }
        override func mouseDown(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func otherMouseDown(with event: NSEvent) {}
        override func scrollWheel(with event: NSEvent) {}
        override var acceptsFirstResponder: Bool { false }
    }

    private var watches: [Tab.ID: Watch] = [:]

    func watch(for id: Tab.ID) -> Watch? { watches[id] }
    func shown(_ id: Tab.ID) -> Bool { watches[id] != nil }
    func held(_ id: Tab.ID) -> Bool { watches[id]?.held == true }

    /// What show_tab says of a tab shown.
    func state(_ id: Tab.ID) -> [String: Any] {
        guard let watch = watches[id] else { return ["shown": false, "held": false] }
        return ["shown": true, "held": watch.held, "offered": watch.offered, "handedBack": watch.handedBack]
    }

    func handedBack(_ id: Tab.ID) -> Int { watches[id]?.handedBack ?? 0 }

    /// The tab watched; `ask`, what the agent asks of you, said in the bar
    /// once you look; `offer`, Take Over offered and said in the bar too,
    /// the page still the agent's until you press it. Nothing is shown for
    /// you: the stage only refreshes if it shows the page already.
    func show(_ tab: Tab, client: String, ask: String?, offer: Bool) {
        let watch = watches[tab.id] ?? Watch(tab: tab, client: client)
        watches[tab.id] = watch
        watch.ask = ask.map { String($0.prefix(300)) } ?? watch.ask
        if offer, !watch.held {
            watch.offered = true
            if watch.ask == nil { watch.ask = Self.offered }
        }
        AgentLab.shared.refresh()
    }

    /// What the bar says of an offer that says nothing else.
    static let offered = "take over this page. It stays the agent's until you press Take Over."

    /// The bar's button: taken over, or handed back.
    func press(_ tab: Tab, client: String) {
        let watch = watches[tab.id] ?? Watch(tab: tab, client: client)
        watches[tab.id] = watch
        if watch.held { handBack(watch) } else { take(watch) }
    }

    private func take(_ watch: Watch) {
        watch.held = true
        watch.offered = false
        AgentLab.shared.refresh()
        AgentLab.shared.keys(to: watch.tab.web)
    }

    private func handBack(_ watch: Watch) {
        watch.held = false
        // Done as asked: the bar no longer says it asks.
        watch.ask = nil
        watch.handedBack += 1
        AgentNeeds.shared.resolve(page: watch.tab.id)
        // The keys out of the page, and with them any password lock (#693).
        SecureInput.resign(watch.tab.web)
        Self.dropLogins(watch.tab.id)
        AgentLab.shared.refresh()
    }

    /// Lun's accounts under a box of a page handed back go with it
    /// (AgentRules.offersLogins).
    private static func dropLogins(_ id: Tab.ID) {
        for browser in Browsers.all { browser.dropChoice(for: id) }
    }

    /// As its buttons would: for the bench, and for Hand Back from a menu.
    func press(_ id: Tab.ID, take wanted: Bool) {
        guard let watch = watches[id] else { return }
        if wanted, !watch.held { take(watch) } else if !wanted, watch.held { handBack(watch) }
    }

    /// No longer watched: hide_tab. The page stays on the stage if it is shown.
    func hide(_ id: Tab.ID) {
        guard let watch = watches.removeValue(forKey: id) else { return }
        if watch.held {
            watch.handedBack += 1
            Self.dropLogins(id)
        }
        AgentNeeds.shared.resolve(page: id)
        AgentLab.shared.refresh()
    }

    /// No longer watched, and the page off your stage and back in the room
    /// at its size: the tab closing, or its agent gone.
    func close(_ id: Tab.ID) {
        hide(id)
        AgentLab.shared.release(id)
    }

    /// Every watch over: the last agent gone.
    func endAll() {
        for watch in watches.values {
            if watch.held { watch.handedBack += 1 }
            AgentNeeds.shared.resolve(page: watch.tab.id)
        }
        watches.removeAll()
    }
}

/// The one bar over an agent's page in your stage: the agent, and whether
/// it works; what it asks of you, or what it is doing; its steps; Submit
/// and Don't for a step it holds (AgentAsk), Take Over or Hand Back; Stop;
/// and back to your tab. A page no agent has any more (AgentDone) is yours
/// to use: only the way back.
struct AgentWatchBar: View {
    @ObservedObject var model: LabModel
    @ObservedObject private var asks = AgentAsk.shared
    @Environment(\.spaceTint) private var tint
    @State private var steps = false

    /// A step held on the page shown, before it submits.
    private var question: (Tab, AgentAsk.Question)? {
        guard let id = model.shownTab, let tab = AgentLab.shared.hosted, tab.id == id,
              let question = asks.question(for: tab) else { return nil }
        return (tab, question)
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.busy && !model.held ? Palette.accent(tint) : Palette.muted)
                .frame(width: 7, height: 7)
                .accessibilityLabel(model.busy ? "Working" : "Idle")
            Text(model.client ?? "Agent")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .fixedSize()
            line
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !model.free {
                CardButton(title: "Steps") { steps.toggle() }
                    .popover(isPresented: $steps, arrowEdge: .bottom) {
                        LabStepsList(model: model)
                            .frame(width: 320, height: 360)
                    }
                if let (tab, _) = question {
                    CardButton(title: "Submit") { AgentAsk.shared.allow(tab) }
                    CardButton(title: "Don’t") { AgentAsk.shared.deny(tab) }
                } else if model.hasPage {
                    CardButton(title: model.held ? "Hand Back" : "Take Over", act: model.press)
                        .help(model.held ? "Give the page back to the agent" : "Use the page yourself; the agent waits until you hand it back")
                }
                CardButton(title: "Stop", act: model.stop)
                    // File › Stop Agent's key stops every agent: said here only
                    // while this is the one there is.
                    .shortcutHelp { keys in
                        let words = "Disconnect it. Its tabs stay where they are."
                        return AgentWords.others == 0 ? keys.tip(words, "file.stopAgent") : words
                    }
            }
            IconButton("xmark", label: "Back to your tab", glyph: 11, size: 24, hit: 24, tip: "Back to your tab", action: model.leave)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
        .overlay(alignment: .bottom) { Palette.hairline.frame(height: 1) }
        // At the top of the window, as with the sidebar on, its host was
        // given the title bar's inset, and the bar's words and buttons sat
        // squeezed against its foot with empty room above them.
        .ignoresSafeArea()
    }

    /// What it asks of you, the page yours, or the page it is on.
    @ViewBuilder private var line: some View {
        if let (_, question) = question {
            // Told to call again: said, so the question left up reads as one
            // still to answer, not one it is stuck on.
            (Text("Submit? ").foregroundColor(Palette.muted) + Text(question.what).foregroundColor(Palette.ink)
                + Text(question.waiting ? "" : " · stopped waiting").foregroundColor(Palette.muted))
                .help(question.said)
        } else if model.held {
            Text("You have the page. It waits until you hand it back.").foregroundStyle(Palette.ink)
        } else if let ask = model.ask {
            Text("asks: ").foregroundColor(Palette.muted) + Text(ask).foregroundColor(Palette.ink)
        } else if model.busy, let now = model.steps.on(model.shownTab).last, !now.done {
            // What it is doing on the page, said for people (AgentPhrases).
            Text(AgentPhrases.doing(now)).foregroundStyle(Palette.ink)
        } else {
            Text(model.title).foregroundStyle(Palette.muted)
        }
    }
}
