import Foundation
import WebKit

// Your dev servers, recorded as an agent's headless pages are: a tab of
// yours on a site on this Mac gets the same hidden inspector
// (AgentInspector) from just before its first request, so what it logged,
// threw and asked the network for is there when an agent asks — whether or
// not an agent was connected when it happened.
//
// Only while "Let coding agents use Lun" is on, and only for a site on this
// Mac: localhost and its subdomains, the loopback addresses and .test
// (DevMode.isLocal), never another site, a private tab or the bench's. A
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
    }

    private var kept: [Tab.ID: Kept] = [:]

    /// Recording, while coding agents may use Lun (AgentControl.start).
    private(set) var on = false

    /// Whether a tab going to `url` is recorded: one of yours, on a site on
    /// this Mac.
    static func records(_ tab: Tab, going url: URL?) -> Bool {
        !tab.shy && !tab.bench && DevServer.matches(url)
    }

    /// Turned on with the agents' setting: every dev tab already open is
    /// recorded from now; turned off, every inspector closes.
    func set(_ on: Bool, tabs: [Tab]? = nil) {
        self.on = on
        guard on else {
            for id in Array(kept.keys) { forget(id) }
            return
        }
        for tab in tabs ?? Browsers.all.flatMap(\.tabs) {
            guard let web = tab.built, !tab.asleep else { continue }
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
        guard on, Self.records(tab, going: url) else {
            forget(tab.id)
            return go()
        }
        if let held = kept[tab.id], held.web === web { return go() }
        forget(tab.id)
        // Web Inspector is up on it: yours, and left as it is.
        guard !(DeveloperInspectorLink(web)?.visible ?? true), let inspector = AgentInspector(web) else { return go() }
        kept[tab.id] = Kept(inspector: inspector, web: web)
        inspector.connect(patience: 1) { [weak self, weak inspector] ok in
            defer { go() }
            guard !ok, let self, let inspector, self.kept[tab.id]?.inspector === inspector else { return }
            AgentControl.log.notice("a dev tab's inspector didn't answer")
            self.forget(tab.id)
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
