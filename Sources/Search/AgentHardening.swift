import WebKit

// The pages a coding agent opens in no window (headless) are pages nobody
// has looked at. From macOS 26.5 they load in WebKit's hardened mode
// (WKSecurityRestrictionMode.maximizeCompatibility): no just-in-time
// compiler, more of the page's memory tagged, and processes of their own.
// Sites work as before, WebAssembly too; long scripts take longer.
//
// Not a site on this Mac (DevServer), which is the developer's own; not an
// agent's live tab, which is signed in as you, nor any tab of yours: whose
// a tab is, is asked at each load.
//
// WebKit reads the mode as a load is decided, and a load in the other mode
// than the page's gets another process. That is a price where a page would
// otherwise have kept its own: a window lost its opener, a jump to a
// #fragment loaded the page afresh, a reload left a second entry in the
// history, and what the inspector was recording (a trace, coverage) stopped
// there. So a load that belongs with a page already up goes in that page's
// mode (`keeps`).

@MainActor
enum AgentHardening {
    /// Whether a load is hardened. `headless`: into an agent's page in no
    /// window. `measured`: for a trace or Lighthouse, timed as in a tab of
    /// a person's. `keeps`: the mode of the page the load belongs with.
    static func wants(_ url: URL, headless: Bool, measured: Bool = false, keeps: Bool? = nil) -> Bool {
        guard headless, !measured else { return false }
        return keeps ?? !DevServer.matches(url)
    }

    /// Whether a load goes no further than the page at `here`: the same
    /// page again, or a jump within it.
    static func stays(on here: URL?, to url: URL, reload: Bool, method: String?) -> Bool {
        reload ? here == url : !PopupGesture.leavesDocument(to: url, from: here, reload: false, method: method)
    }

    // MARK: - asked for

    /// Before a headless page's view is made: its first process is one of
    /// the hardened already, not one thrown away at its first load.
    /// (macOS 26.5: Xcode 27 says the mode came in 26.4, Xcode 26, which the
    /// tests on GitHub are built with, says 26.5.)
    static func begin(_ configuration: WKWebViewConfiguration, at url: URL) {
        guard #available(macOS 26.5, *), wants(url, headless: true) else { return }
        configuration.defaultWebpagePreferences.securityRestrictionMode = .maximizeCompatibility
    }

    /// For one top-level load, from Browser's policy decision.
    static func apply(to preferences: WKWebpagePreferences, for action: WKNavigationAction, in tab: Tab?, of browser: Browser?) {
        guard #available(macOS 26.5, *), let tab, let web = tab.built, let url = action.request.url else { return }
        let headless = tab.agent && !tab.asYou
        // Any other tab is left as WebKit has it, unless it began as one of
        // these. Lockdown Mode is stricter, and stays.
        guard headless || web.configuration.defaultWebpagePreferences.securityRestrictionMode == .maximizeCompatibility,
              preferences.securityRestrictionMode != .lockdown else { return }
        let keeps = headless ? kept(action, to: url, in: tab, web, of: browser) : nil
        preferences.securityRestrictionMode = wants(url, headless: headless, measured: lifted.contains(tab.id), keeps: keeps)
            ? .maximizeCompatibility : .none
    }

    /// The mode of the page a load belongs with, if it does with one: its
    /// opener's, for a window that has one (WebKit's `_hasOpener`); its own,
    /// for a load that stays on it, and for a blank or generated page, which
    /// is of its making.
    private static func kept(_ action: WKNavigationAction, to url: URL, in tab: Tab, _ web: WKWebView, of browser: Browser?) -> Bool? {
        if let id = tab.opener, let opener = browser?.agentPages.first(where: { $0.id == id }),
           action.responds(to: NSSelectorFromString("_hasOpener")), action.value(forKey: "_hasOpener") as? Bool == true {
            return on(opener)
        }
        // Going back or forward, WebKit's list is already at the page to
        // come, not the one still up.
        let stays = action.navigationType != .backForward
            && stays(on: web.backForwardList.currentItem?.url, to: url, reload: action.navigationType == .reload, method: action.request.httpMethod)
        return stays || DevMode.host(of: url) == nil ? on(tab) : nil
    }

    // MARK: - what is so

    /// Whether the page up in the tab runs without the compiler, as its
    /// process says rather than as it was asked for: WebKit has a program
    /// for these pages, and one for Lockdown Mode's, which has no compiler
    /// either. Nil while it has no process.
    static func on(_ tab: Tab) -> Bool? {
        tab.built.flatMap(Stuck.process).flatMap(Stuck.program).map {
            $0.hasSuffix(".EnhancedSecurity") || $0.hasSuffix(".CaptivePortal")
        }
    }

    /// A measurement's answer, with the mode the page was measured in.
    static func said(_ out: [String: Any], _ tab: Tab) -> [String: Any] {
        guard out["error"] == nil else { return out }
        let hardened = on(tab) == true
        var out = out
        out["hardened"] = hardened
        if hardened { out["note"] = slower }
        return out
    }

    static let slower = "Scripts ran without WebKit's just-in-time compiler, so times are longer than in a person's own tab."

    /// For the bench's `agents`: every agent's page and the process it runs in.
    static var state: [[String: Any]] {
        Browsers.all.flatMap(\.agentPages).map { tab in
            let process = tab.built.flatMap(Stuck.process)
            return ["id": Bench.short(tab), "url": tab.pageAddress?.absoluteString ?? "", "asYou": tab.asYou,
                    "process": Int(process ?? 0), "program": process.flatMap(Stuck.program) ?? "", "hardened": on(tab) == true]
        }
    }

    // MARK: - lifted, to measure

    /// Pages being measured: loaded without it until the measurement is over.
    private static var lifted = Set<Tab.ID>()

    static func lift(_ tab: Tab, asking inspector: AgentInspector) {
        lifted.insert(tab.id)
        // WebKit slows its hidden inspector page the longer it is out of
        // sight, and a load into another process waits for that page's
        // answer: seconds, or for ever. Asked something meanwhile, it stays
        // awake.
        Task { @MainActor in
            while lifted.contains(tab.id), on(tab) == true {
                inspector.call("return lunAgent.count();") { _ in }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    static func over(_ tab: Tab) { lifted.remove(tab.id) }

    /// Recording begun (`body`, in the inspector's page) on a page that is
    /// about to load again for it. A recording doesn't follow the page into
    /// another process, so a hardened one is loaded without the mode first:
    /// by its own place in the history, as a reload would add one.
    static func record(_ tab: Tab, loading: Bool, by inspector: AgentInspector, _ body: String,
                       _ done: @escaping (Result<Any?, AgentRefusal>) -> Void) {
        guard loading else { return inspector.call(body, [:], done) }
        let here = on(tab) == true ? tab.web.backForwardList.currentItem : nil
        lift(tab, asking: inspector)
        guard let here else { return inspector.call(body, [:], done) }
        Task { @MainActor in
            tab.web.go(to: here)
            await AgentAudits.settle(tab.web, timeout: 30, quiet: 0.2)
            // An answer from the page in its new process first, so the
            // recording begins there and not in the one it left.
            inspector.call("return await lunAgent.mark();") { _ in inspector.call(body, [:], done) }
        }
    }
}
