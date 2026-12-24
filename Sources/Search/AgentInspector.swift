import AppKit
import WebKit

// WebKit's inspector on a coding agent's headless page: connected without a
// window before the page's first load, so what the page logs, what it
// throws and what it asks the network for are recorded from its first
// request. An agent's headless pages have one: their cookies and storage
// are the agent's connection's, and nothing of yours is in them, so all the
// inspector sees is the agent's own. Of your tabs, only one on a dev server
// on this Mac does (DevTabRecorder), and only while agents may use Lun.
//
// The link is DeveloperInspectorLink, shared with Developer Tools. The
// script (AgentInspectorScript) runs in WebKit's hidden inspector page,
// never in the site's, and keeps the page's last messages and requests
// there until the agent asks for them. A WebKit without the names the link
// asks for gives no inspector, and the tools that need one say so.

@MainActor
final class AgentInspector {
    private let link: DeveloperInspectorLink
    private weak var web: WKWebView?
    /// Whether the script answered once: recording.
    private(set) var ready = false
    /// Calls waiting for the script to be put in.
    private var waiting: [(Bool) -> Void] = []
    private var connecting = false
    /// When the link was last asked to connect.
    private var asked = Date.distantPast
    /// Which connect an answer belongs to: one that came too late, or after
    /// the inspector closed, is let fall.
    private var attempt = 0

    /// The page's inspector, if this WebKit has every name the link asks for.
    init?(_ web: WKWebView) {
        guard let link = DeveloperInspectorLink(web) else { return nil }
        self.link = link
        self.web = web
    }

    /// Connected, with the script in, within `patience`; true once it
    /// answers. A page with no process yet gets one: connecting starts it.
    func connect(patience: TimeInterval = 3, _ done: @escaping (Bool) -> Void) {
        if ready { return done(true) }
        waiting.append(done)
        guard !connecting else { return }
        connecting = true
        attempt += 1
        let mine = attempt
        asked = Date()
        link.connect()
        install(until: Date().addingTimeInterval(patience), mine)
        // An inspector page that never answers (WebKit doesn't load a fresh
        // one for an app that is hidden) is given up on all the same.
        DispatchQueue.main.asyncAfter(deadline: .now() + patience + 0.1) { [weak self] in
            guard let self, self.connecting, self.attempt == mine else { return }
            self.finish(false)
        }
    }

    private func install(until deadline: Date, _ mine: Int) {
        guard connecting, attempt == mine else { return }
        guard let frontend = link.frontend(besides: web) else {
            // Asked while WebKit was still closing the last one, the
            // connect is lost: asked again, each half second.
            if Date().timeIntervalSince(asked) > 0.5 {
                asked = Date()
                link.connect()
            }
            return again(until: deadline, mine)
        }
        frontend.evaluateJavaScript(AgentInspectorScript.source) { [weak self] result, _ in
            guard let self, self.connecting, self.attempt == mine else { return }
            guard result as? Bool == true else { return self.again(until: deadline, mine) }
            let answered = FirstAnswer()
            frontend.callAsyncJavaScript("return await lunAgent.ready();", arguments: [:], in: nil, in: .page) { [weak self] ready in
                guard answered.first(), let self, self.connecting, self.attempt == mine else { return }
                if (try? ready.get()) as? Bool == true {
                    self.finish(true)
                } else {
                    self.again(until: deadline, mine)
                }
            }
            // WebKit slows the timers of a page out of sight the longer it
            // stays so, and this one never shows: the script's own
            // half-second bound on ready() came to outlast the patience, and
            // a dev tab went unrecorded. Bounded here as well, on whether
            // the page's target is there, which needs no timer.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.connecting, self.attempt == mine, answered.first() else { return }
                frontend.evaluateJavaScript("lunAgent.targeted()") { [weak self] targeted, _ in
                    guard let self, self.connecting, self.attempt == mine else { return }
                    if targeted as? Bool == true {
                        self.finish(true)
                    } else {
                        self.again(until: deadline, mine)
                    }
                }
            }
        }
    }

    private func again(until deadline: Date, _ mine: Int) {
        guard Date() < deadline else { return finish(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in self?.install(until: deadline, mine) }
    }

    private func finish(_ ok: Bool) {
        connecting = false
        ready = ok
        let calls = waiting
        waiting = []
        for call in calls { call(ok) }
    }

    /// The script's answer, as callAsyncJavaScript gives it: `body` runs in
    /// the inspector page with `arguments` as its variables. A frontend
    /// WebKit made afresh (it does, now and then) gets the script again
    /// first; what the old one recorded is gone with it.
    /// The console's errors and the failed requests since the page last
    /// loaded, of how many: the Agent Lab's status line, and Developer
    /// Mode's.
    func tally(_ done: @escaping (LabTally?) -> Void) {
        call("return lunAgent.tally();") { result in
            guard let counts = (try? result.get()) as? [String: Any] else { return done(nil) }
            done(LabTally(errors: counts["errors"] as? Int ?? 0, failed: counts["failed"] as? Int ?? 0, total: counts["total"] as? Int ?? 0))
        }
    }

    func call(_ body: String, _ arguments: [String: Any] = [:], _ done: @escaping (Result<Any?, AgentRefusal>) -> Void) {
        guard let frontend = link.frontend(besides: web) else {
            return done(.failure(AgentRefusal(code: "no_inspector", message: "The page's inspector is gone")))
        }
        frontend.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { [weak self] result in
            switch result {
            case .success(let value):
                done(.success(value))
            case .failure(let error):
                let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                if message.contains("Can't find variable: lunAgent"), let self, self.ready {
                    // Not when that is Web Inspector, opened since the last
                    // one closed: yours, and left up (DevTabRecorder).
                    guard !self.link.visible else {
                        return done(.failure(AgentRefusal(code: "no_inspector", message: "Web Inspector is open on this page")))
                    }
                    self.ready = false
                    self.connect { ok in
                        guard ok else {
                            return done(.failure(AgentRefusal(code: "no_inspector", message: "The page's inspector couldn't be reached")))
                        }
                        self.call(body, arguments, done)
                    }
                    return
                }
                done(.failure(AgentRefusal(code: "inspector", message: String(message.prefix(2000)))))
            }
        }
    }

    /// Web Inspector's own window is up over it.
    var visible: Bool { link.visible }

    func close() {
        if connecting { finish(false) }
        ready = false
        link.close()
    }
}

/// True the first time it is asked, and never again.
private final class FirstAnswer {
    private var done = false
    func first() -> Bool {
        defer { done = true }
        return !done
    }
}
