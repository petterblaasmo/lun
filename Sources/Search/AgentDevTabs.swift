import Combine
import Foundation
import WebKit

// Your dev servers, recorded as an agent's headless pages are: a tab of
// yours on a site on this Mac gets the same hidden inspector
// (AgentInspector) from just before its first request, so what it logged,
// threw and asked the network for is there when an agent asks — whether or
// not an agent was connected when it happened.
//
// While "Let coding agents use Lun" is on, or while the site is in
// Developer Mode (DevMode, on by itself for these unless Settings › Agents &
// Developer says otherwise), for your own dev environment's status line
// and problems. Only ever a site on this Mac: localhost and its
// subdomains, the loopback addresses and .test (DevMode.isLocal), never
// another site, a private tab or the bench's. A
// tab that goes from your dev server to any other site has its inspector
// closed before the request leaves, and what it had recorded goes with it.
//
// It is the inspector Web Inspector uses. Up on the tab when the recorder
// would connect, Web Inspector is yours and is left alone; closed later,
// what the hidden one had recorded is gone, and recording starts again from
// the next load.

/// A site this Mac serves: what a dev server answers at.
@MainActor
enum DevServer {
    static func matches(_ url: URL?) -> Bool {
        guard let host = DevMode.host(of: url) else { return false }
        return DevMode.isLocal(host)
    }
}

@MainActor
final class DevTabRecorder {
    static let shared = DevTabRecorder()

    private struct Kept {
        let inspector: AgentInspector
        weak var web: WKWebView?
        weak var tab: Tab?
    }

    private var kept: [Tab.ID: Kept] = [:]
    private var watching: Set<AnyCancellable> = []

    /// Recording for agents, while coding agents may use Lun
    /// (AgentControl.start).
    private(set) var on = false

    init(mode: DevMode? = nil) {
        let mode = mode ?? .shared
        self.mode = mode
        // Developer Mode turned on or off for a site, or for every site on
        // this Mac at once: its open tabs follow.
        mode.$sites.dropFirst().merge(with: Shared.prefs.$developerLocal.dropFirst().map { _ in [String: Bool]() })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
            .store(in: &watching)
    }

    private let mode: DevMode

    /// Whether a tab going to `url` may be recorded at all: one of yours, on
    /// a site on this Mac.
    static func records(_ tab: Tab, going url: URL?) -> Bool {
        !tab.shy && !tab.bench && DevServer.matches(url)
    }

    /// Whether it is now: for agents, or for its site's Developer Mode.
    func wants(_ tab: Tab, going url: URL?) -> Bool {
        Self.records(tab, going: url) && (on || mode.isOn(url, shy: tab.shy))
    }

    /// Turned on with the agents' setting: every dev tab already open is
    /// recorded from now; turned off, only those in Developer Mode stay.
    func set(_ on: Bool, tabs: [Tab]? = nil) {
        self.on = on
        follow(tabs)
    }

    /// Every open tab recorded or let go, as it should be now: one started
    /// records from here on, the rest from its next load.
    func follow(_ tabs: [Tab]? = nil) {
        for (id, held) in kept where !(held.tab.map { wants($0, going: $0.pageAddress) } ?? false) { forget(id) }
        for tab in tabs ?? Browsers.all.flatMap(\.tabs) {
            guard let web = tab.built, !tab.asleep, wants(tab, going: tab.pageAddress) else {
                forget(tab.id)
                continue
            }
            going(tab, web, to: tab.pageAddress)
        }
    }

    /// The tab's own frame is about to go to `url` (Browser's decide):
    /// recorded from before the request when it is a dev server, and let go
    /// when it isn't. `go` lets the request leave: at once, but for a dev
    /// server's first load in the tab, which waits for its inspector to
    /// answer (a second at most), as an agent's headless page does.
    func going(_ tab: Tab, _ web: WKWebView, to url: URL?, _ go: @escaping () -> Void = {}) {
        prune()
        guard wants(tab, going: url) else {
            forget(tab.id)
            return go()
        }
        if let held = kept[tab.id], held.web === web { return go() }
        forget(tab.id)
        // Web Inspector is up on it: yours, and left as it is.
        guard !(DeveloperInspectorLink(web)?.visible ?? true), let inspector = AgentInspector(web) else { return go() }
        kept[tab.id] = Kept(inspector: inspector, web: web, tab: tab)
        // The request waits a second at most; the inspector is given longer,
        // as one WebKit makes afresh for a page it inspected before takes
        // seconds, and records from the next load once it answers.
        let once = Once()
        let leave: @MainActor () -> Void = { if once.first() { go() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { leave() } }
        inspector.connect(patience: 15) { [weak self, weak inspector] ok in
            defer { leave() }
            // What you had it emulate, on the inspector anew (DevEmulation).
            let emulation = DevMode.shared.emulation(for: tab)
            if ok, emulation != DevEmulation() { emulation.apply(to: tab, only: inspector) }
            guard !ok, let self, let inspector, self.kept[tab.id]?.inspector === inspector else { return }
            AgentControl.log.notice("a dev tab's inspector didn't answer")
            self.forget(tab.id)
        }
    }

    /// True the first time it is asked, and never again.
    private final class Once {
        private var done = false
        func first() -> Bool {
            defer { done = true }
            return !done
        }
    }

    /// The recording inspector of a tab, once it answers. One whose view
    /// went (asleep, or rebuilt) is let go.
    func inspector(for tab: Tab) -> AgentInspector? {
        prune()
        guard let held = kept[tab.id], held.web != nil, held.web === tab.built, held.inspector.ready else { return nil }
        return held.inspector
    }

    func recording(_ id: Tab.ID) -> Bool { kept[id] != nil }

    /// What a tab's recorder counted since its last load, for Developer
    /// Mode's status line; nil for a tab it doesn't record.
    func tally(_ tab: Tab, _ done: @escaping (LabTally?) -> Void) {
        guard let inspector = inspector(for: tab) else { return done(nil) }
        inspector.tally(done)
    }

    /// The tab closed or went to sleep: its inspector with it. Web
    /// Inspector opened over it since is yours, and stays.
    func forget(_ id: Tab.ID) {
        guard let held = kept.removeValue(forKey: id) else { return }
        if !held.inspector.visible { held.inspector.close() }
    }

    private func prune() {
        for (id, held) in kept where held.web == nil { forget(id) }
    }
}
