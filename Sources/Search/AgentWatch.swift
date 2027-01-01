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
        /// Hand Back pressed, the extensions' frames being emptied first:
        /// still yours, and no new one of theirs loads.
        var returning = false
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
    /// Whether an extension's frame may load there now (AgentRules.mayLoad).
    func takesFrames(_ id: Tab.ID) -> Bool { watches[id].map { $0.held && !$0.returning } ?? false }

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
        AgentLab.shared.objectWillChange.send()
        AgentLab.shared.keys(to: watch.tab.web)
        fillFrames(of: watch.tab)
    }

    private func handBack(_ watch: Watch) {
        guard !watch.returning else { return }
        watch.returning = true
        // At once with none there; a moment later otherwise.
        emptyFrames(of: watch.tab) { [weak self] in self?.handedOver(watch) }
    }

    private func handedOver(_ watch: Watch) {
        watch.returning = false
        guard watch.held, watches[watch.tab.id] === watch else { return }
        watch.held = false
        // Done as asked: the bar no longer says it asks.
        watch.ask = nil
        watch.handedBack += 1
        AgentNeeds.shared.resolve(page: watch.tab.id)
        // The keys out of the page, and with them any password lock (#693).
        SecureInput.resign(watch.tab.web)
        Self.dropLogins(watch.tab.id)
        AgentLab.shared.refresh()
        // Its row says no longer that it waits (AgentPageRow).
        AgentLab.shared.objectWillChange.send()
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
            emptyFrames(of: watch.tab)
        }
        AgentNeeds.shared.resolve(page: id)
        AgentLab.shared.refresh()
        AgentLab.shared.objectWillChange.send()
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
            if watch.held {
                watch.handedBack += 1
                emptyFrames(of: watch.tab)
            }
            AgentNeeds.shared.resolve(page: watch.tab.id)
        }
        watches.removeAll()
    }

    // MARK: extensions' frames

    // A live page has extensions' frames (a password manager's menu) only
    // while you have it. One asked for before, say by the agent's own click
    // in the box, was refused and stayed empty after you took the page over,
    // the extension thinking its menu up; one still there as you handed it
    // back stayed up, your accounts in it, for the agent to picture and
    // click. So each is kept account of: empty while the agent has the page,
    // and as its extension asked for it while you do.
    private var frames: [Tab.ID: [(frame: WKFrameInfo, url: URL)]] = [:]
    /// The most put back at a take-over: a page can ask for any number.
    private static let mostFrames = 16

    /// An extension's frame asked to load in `tab`, let in or not.
    func framed(_ frame: WKFrameInfo, _ url: URL, in tab: Tab) {
        frames[tab.id, default: []].append((frame, url))
        // Refused ones only: every one let in has to be emptied again.
        if !takesFrames(tab.id), let count = frames[tab.id]?.count, count > Self.mostFrames { frames[tab.id]?.removeFirst() }
    }

    /// Its page gone for good.
    func forgetFrames(of id: Tab.ID) { frames[id] = nil }

    /// Taken over: those left empty, loaded. Each is asked about again as it
    /// loads, and so noted anew; one gone since is no longer.
    private func fillFrames(of tab: Tab) {
        guard let kept = frames.removeValue(forKey: tab.id), let web = tab.built else { return }
        for (frame, url) in kept.suffix(Self.mostFrames) {
            web.callAsyncJavaScript("if (location.href === 'about:blank') location.replace(url)",
                                    arguments: ["url": url.absoluteString], in: frame, in: Web.world) { _ in }
        }
    }

    /// Handed back: every one emptied, then `done`. If one can't be, the
    /// page is loaded again rather than given to the agent with it there.
    private func emptyFrames(of tab: Tab, then done: @escaping () -> Void = {}) {
        guard let kept = frames[tab.id], !kept.isEmpty, let web = tab.built else { return done() }
        final class Count { var left: Int; var over = false; init(_ left: Int) { self.left = left } }
        let count = Count(kept.count)
        func finish(emptied: Bool) {
            guard !count.over else { return }
            count.over = true
            if !emptied {
                frames[tab.id] = nil
                web.reload()
            }
            done()
        }
        for (frame, _) in kept {
            // Its content goes in the same turn; the empty page after it
            // ends its scripts, and any load still on its way.
            web.callAsyncJavaScript("document.documentElement?.remove(); location.replace('about:blank')",
                                    in: frame, in: Web.world) { result in
                MainActor.assumeIsolated {
                    if case .failure(let error) = result, !Self.frameGone(error) { return finish(emptied: false) }
                    count.left -= 1
                    if count.left == 0 { finish(emptied: true) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(emptied: false) }
    }

    /// The frame was taken out of the page since: nothing left to empty.
    private static func frameGone(_ error: Error) -> Bool {
        (error as? WKError)?.code == .javaScriptInvalidFrameTarget
    }
}

/// The one bar over an agent's page in your stage: the agent, whether it
/// works, and its Stop (AgentChip, as in the line under a tab of yours);
/// what it asks of you, still there once you have the page to do it, or what
/// it is doing; its steps; Take Over or Hand Back; and back to your tab. In
/// the space's colour while the page is yours, as the page then looks like
/// any of your own. A step it holds (AgentAsk) is asked about on the page
/// (LabAskView). A page no agent has any more (AgentDone) is yours to use:
/// only the way back.
struct AgentWatchBar: View {
    @ObservedObject var model: LabModel
    @ObservedObject private var asks = AgentAsk.shared
    @State private var steps = false

    /// A step is held on the page shown, before it submits.
    private var asking: Bool {
        guard let id = model.shownTab, let tab = AgentLab.shared.hosted, tab.id == id else { return false }
        return asks.question(for: tab) != nil
    }

    /// What it asks of you; not the offer that says nothing else, once taken.
    private var ask: String? {
        model.held && model.ask == AgentWatch.offered ? nil : model.ask
    }

    var body: some View {
        HStack(spacing: 8) {
            // First, where a browser's way back is, and in words: a cross
            // at the far end read as closing the agent's page.
            Button(action: model.leave) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text("Back")
                }
            }
            .buttonStyle(FootChip(tint: Palette.ink))
            .accessibilityLabel("Back to your tab")
            .help(model.held ? "Back to your tab; \(name) keeps waiting" : model.free ? "Back to your tab" : "Back to your tab (Esc)")
            AgentChip(name: name, lit: model.busy && !model.held, stop: model.free ? nil : model.stop)
            if let place = model.place { AgentPlace(space: place, said: true) }
            line
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !model.free {
                // Nothing is done while the page is yours.
                if !model.held {
                    Button("Steps") { steps.toggle() }
                        .buttonStyle(FootChip(on: steps))
                        .help("What it did on this page")
                        .popover(isPresented: $steps, arrowEdge: .bottom) {
                            LabStepsList(model: model)
                                .frame(width: 320, height: 360)
                                .environment(\.spaceTint, model.tint)
                        }
                }
                if model.hasPage {
                    Pill(model.held ? "Hand Back" : "Take Over", filled: model.held, action: model.press)
                        .help(model.held ? "Give the page back to \(name)" : "Use the page yourself; \(name) waits until you hand it back")
                }
            }
        }
        .environment(\.spaceTint, model.tint)
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.accent(model.tint).opacity(model.held ? 0.14 : 0))
        .background(Palette.ground)
        .animation(Motion.quick, value: model.held)
        .overlay(alignment: .bottom) { Palette.hairline.frame(height: 1) }
    }

    private var name: String { model.client ?? "Agent" }

    /// What it asks of you, the page yours, or the page it is on.
    @ViewBuilder private var line: some View {
        if asking {
            Text("Waiting for you").foregroundStyle(Palette.ink)
        } else if let ask {
            (Text("asks: ").foregroundColor(Palette.muted) + Text(ask).foregroundColor(Palette.ink)).help(ask)
        } else if model.held {
            Text("Waiting while you use the page").foregroundStyle(Palette.ink)
        } else if model.busy, let now = model.steps.on(model.shownTab).last, !now.done {
            // What it is doing on the page, said for people (AgentPhrases).
            Text(AgentPhrases.doing(now)).foregroundStyle(Palette.ink)
        } else {
            Text(model.title).foregroundStyle(Palette.muted)
        }
    }
}
