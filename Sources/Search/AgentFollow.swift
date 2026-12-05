import AppKit

// Watching, from an agent's line (AgentLine): the window goes to the tab of
// yours the agent works in, so you can see what it does. Only once you have
// left Lun alone a few seconds, so a tab is never taken from under your
// hands while you click or type; and only while the agent is working. Off
// unless you turn it on, for that agent only, and gone with it. (Watching a
// headless page in the Agent Lab is AgentWatch's.)

@MainActor
final class AgentFollow {
    static let shared = AgentFollow()

    /// How long Lun is left alone before the window follows.
    static let quiet: TimeInterval = 3

    /// The bench's, in a test run: a shorter quiet.
    var quietForTest: TimeInterval?

    /// The tab to go to once you have left Lun alone, in its window; and
    /// whether its agent is still working, asked when the time comes.
    private weak var tab: Tab?
    private weak var browser: Browser?
    private var working: () -> Bool = { false }
    private var touched = ProcessInfo.processInfo.systemUptime
    private var monitor: Any?
    private var timer: Timer?

    /// Your last click, key or scroll in Lun.
    func touch() { touched = ProcessInfo.processInfo.systemUptime }

    var quietNow: Bool {
        ProcessInfo.processInfo.systemUptime - touched >= (quietForTest ?? Self.quiet)
    }

    /// Whether the window is still to follow to a tab.
    var pending: Bool { tab != nil }

    /// The agent works in this tab of yours now: go to it, now or once Lun
    /// has been left alone.
    func follow(_ tab: Tab, in browser: Browser, while working: @escaping () -> Bool) {
        listen()
        self.tab = tab
        self.browser = browser
        self.working = working
        tick()
        guard self.tab != nil, timer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { AgentFollow.shared.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Watching turned off, or its agent gone.
    func drop() {
        tab = nil
        browser = nil
        working = { false }
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let tab, let browser, browser.tabs.contains(where: { $0 === tab }), working() else { return drop() }
        if browser.activeID == tab.id { return drop() }
        guard quietNow else { return }
        browser.select(tab)
        drop()
    }

    /// Clicks, keys and scrolls in any of Lun's windows are yours: the
    /// bench's commands and an agent's own events never come through here.
    /// From an agent's first tab in your window: in an agent's page, they
    /// also make that tab yours (AgentControl.touched).
    func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown,
                                                              .otherMouseDown, .scrollWheel]) { event in
            MainActor.assumeIsolated {
                AgentFollow.shared.touch()
                AgentControl.shared.touched(by: event)
            }
            return event
        }
    }
}
