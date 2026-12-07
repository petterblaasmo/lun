import AppKit
import WebKit

// Watching an agent's tab, and taking it over: show_tab puts the agent's
// own page in the Agent Lab (AgentLab.swift), where you watch what it does
// — nothing you do there reaches the page — until you press Take Over (or
// the agent asks you to: a sign-in, a two-factor step, a CAPTCHA). Then
// the page is yours to use, and the agent is refused everything on that
// tab, reading included, until you press Hand Back. Whatever you did stays
// in the tab's store: signed in to a profile (AgentProfiles), it stays
// signed in for the next connection too.
//
// It never takes your focus: no Lun made active, no window made key. The
// Lab is already where you can see it, or behind your windows until you
// bring it forward (Window › Agent Lab).

@MainActor
final class AgentWatch {
    static let shared = AgentWatch()

    final class Watch {
        let tab: Tab
        let client: String
        var ask: String?
        var held = false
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
        return ["shown": true, "held": watch.held, "handedBack": watch.handedBack]
    }

    func handedBack(_ id: Tab.ID) -> Int { watches[id]?.handedBack ?? 0 }

    /// The tab in the Lab; `ask`, what the agent asks of you, said in the
    /// bar; `hold`, the page yours at once.
    func show(_ tab: Tab, client: String, ask: String?, hold: Bool) {
        let lab = AgentLab.shared
        lab.open()
        let watch = watches[tab.id] ?? Watch(tab: tab, client: client)
        watches[tab.id] = watch
        watch.ask = ask.map { String($0.prefix(300)) } ?? watch.ask
        lab.host(tab, client: client)
        if hold, !watch.held { take(watch) } else { lab.refresh() }
        if hold || ask != nil { lab.nudge() }
    }

    /// The Lab's button: taken over, or handed back.
    func press(_ tab: Tab, client: String) {
        let watch = watches[tab.id] ?? Watch(tab: tab, client: client)
        watches[tab.id] = watch
        if watch.held { handBack(watch) } else { take(watch) }
    }

    private func take(_ watch: Watch) {
        watch.held = true
        AgentLab.shared.refresh()
        AgentLab.shared.keys(to: watch.tab.web)
    }

    private func handBack(_ watch: Watch) {
        watch.held = false
        watch.handedBack += 1
        AgentNeeds.shared.resolve(page: watch.tab.id)
        // The keys out of the page, and with them any password lock (#693).
        SecureInput.resign(watch.tab.web)
        AgentLab.shared.refresh()
    }

    /// As its buttons would: for the bench, and for Hand Back from a menu.
    func press(_ id: Tab.ID, take wanted: Bool) {
        guard let watch = watches[id] else { return }
        if wanted, !watch.held { take(watch) } else if !wanted, watch.held { handBack(watch) }
    }

    /// No longer watched: hide_tab. The page stays on the Lab's stage.
    func hide(_ id: Tab.ID) {
        guard let watch = watches.removeValue(forKey: id) else { return }
        if watch.held { watch.handedBack += 1 }
        AgentNeeds.shared.resolve(page: id)
        AgentLab.shared.refresh()
    }

    /// No longer watched, and the page out of the Lab and back in the room
    /// at its size: the tab closing, or its agent gone.
    func close(_ id: Tab.ID) {
        hide(id)
        AgentLab.shared.release(id)
    }

    /// Every watch over: the Lab closed.
    func endAll() {
        for watch in watches.values {
            if watch.held { watch.handedBack += 1 }
            AgentNeeds.shared.resolve(page: watch.tab.id)
        }
        watches.removeAll()
    }
}
