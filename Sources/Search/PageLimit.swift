import Foundation
import WebKit

// A ceiling on the memory open pages hold together (Search's #998).
//
// Sleep goes by the clock (see Sleep.swift), and the clock bounds nothing: a
// morning of heavy pages each under Heavy's line, or a space full of pins,
// which the clock never puts to sleep while that space is on screen, grew
// until macOS swapped and everything on the Mac slowed down. So once a minute
// Lun adds up what its pages' processes hold, over every window and space,
// and past the ceiling puts the page used longest ago to sleep, then the
// next, until the others fit.
//
// The ceiling is half of the Mac's memory, and a quarter with 8 GB or less,
// where macOS and the app beside Lun need more than half between them. No
// choice in Settings: what fits is the Mac's to say, and a Mac with room to
// spare never notices.
//
// It is one look for the whole app, not one a window, since the memory is one.
// What stays awake is what stays awake for Put to Sleep by hand (Browser.awake):
// what is on screen in any window, sound, calls, a screen recording, downloads,
// anything typed, a question waiting, developer tools, sites kept awake, pins
// whose site may notify. So does a page an agent works in, and any page used
// in the last five minutes, so going back and forth never waits for a page.
// It is no hard cap, then: a page on screen can hold more than all of it.
// Pins in the space on screen do sleep, each in its place in the row.
//
// A page whose sound was paused part-way starts over when it wakes, so those
// go last, once the rest weren't enough.
//
// Pages can share a process, a link's with the page it was opened from, and
// macOS gets nothing back until the last of them goes. So it is processes
// that are counted and let go, whole or not at all.
//
// Counted by the page each tab shows. A tab gone on to another site can keep
// the page before it in a process of its own, for Back, and WebKit doesn't
// say which: that one isn't counted until its tab sleeps, and then both go.
// The side panel's website counts too, up or kept since it closed; kept, it
// takes its turn with the tabs, by when the panel closed.
enum PageLimit {
    /// What open pages may hold together on a Mac with this much memory.
    static func share(of memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> UInt64 {
        memory <= 8 << 30 ? memory / 4 : memory / 2
    }

    // MARK: - which process goes next

    /// An open page, as the ceiling sees it.
    struct Page {
        /// Its process, and what that holds, shared with others or not.
        let pid: pid_t
        let bytes: UInt64
        /// When it was last looked at, or last heard.
        let used: Date
        /// Something keeps it awake, whatever the total.
        var kept = false
        /// Its sound was paused part-way: asleep, it would lose its place.
        var paused = false
    }

    /// Used within this long, a page stays whatever the total: the least
    /// Sleep ever waits with memory to spare (Heavy.wait).
    static let recent: TimeInterval = Heavy.wait

    /// The process to let go of next: the one used longest ago of those whose
    /// every page may sleep, one with a paused player after all the others.
    /// Nil once the pages fit in `ceiling`, or when none is left that may go.
    /// `tried`: those this pass has asked already.
    static func next(_ pages: [Page], over ceiling: UInt64, tried: Set<pid_t> = [], now: Date = Date()) -> pid_t? {
        let processes = Dictionary(grouping: pages, by: \.pid)
        guard processes.values.reduce(0, { $0 + ($1.first?.bytes ?? 0) }) > ceiling else { return nil }
        return processes
            .filter { pid, pages in
                !tried.contains(pid) && pages.allSatisfy { !$0.kept && now.timeIntervalSince($0.used) >= recent }
            }
            // Used when the last of its pages was.
            .map { pid, pages in (pid: pid, paused: pages.contains(where: \.paused), used: pages.map(\.used).max() ?? now) }
            .min { $0.paused != $1.paused ? $1.paused : ($0.used, $0.pid) < ($1.used, $1.pid) }?.pid
    }
}

// MARK: - the look

@MainActor
extension PageLimit {
    /// The one timer.
    private(set) static var timer: Timer?
    /// A pass still going: each sleep takes a moment, and a slow page more.
    private static var looking = false

    /// Started once, with the first window's own look for sleep.
    static func watch() {
        guard timer == nil else { return }
        let made = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in await look() }
        }
        made.tolerance = 15
        RunLoop.main.add(made, forMode: .common)
        timer = made
    }

    /// What open pages may hold now, nil for no ceiling: with tabs set never
    /// to sleep, they don't here either.
    ///
    /// In the tests and the bench, only what `sleep.limit` says, in
    /// megabytes: whether a test's pages sleep never hangs on how much memory
    /// its Mac has. A run started to be measured has the Mac's share, as
    /// people do, and so does a dev build somebody opened.
    static var allowed: UInt64? {
        guard Shared.prefs.sleepsTabs else { return nil }
        guard Store.testing else { return share() }
        let set = Store.settings.integer(forKey: "sleep.limit")
        if set > 0 { return UInt64(set) << 20 }
        return getenv("SEARCH_PROBE") == nil || Store.measuring ? share() : nil
    }

    /// One pass: while the pages hold more than the ceiling, the process used
    /// longest ago is let go, and the rest are measured again. Each is asked
    /// once, so a pass ends even when what stays awake is over by itself.
    /// False when another was still going.
    @discardableResult
    static func look(weigh: @MainActor (pid_t) -> UInt64 = { Heavy.footprint($0) ?? 0 }) async -> Bool {
        guard !looking else { return false }
        looking = true
        defer { looking = false }
        var tried: Set<pid_t> = []
        var waited = 0
        // Read each time round: a setting may have changed meanwhile.
        while let allowed {
            guard let pid = next(open(weigh), over: allowed, tried: tried) else { break }
            // The clock is putting tabs to sleep this moment (sleepInTurn),
            // and theirs may be all it takes: a page more than needed would
            // go before they have. Half a minute at most.
            if waited < 300, Browsers.all.contains(where: \.sleepLineMoves) {
                waited += 1
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            tried.insert(pid)
            await sleep(pid)
        }
        return true
    }

    /// Every page view open, small windows', peeks' and agents' own too. Only
    /// a tab of a window's rows, or a page an agent left, may sleep; what is
    /// neither keeps its process.
    ///
    /// Not a view its tab let go of (Tab.discard takes its delegate): it
    /// stays in memory two seconds more (Web.heldGrace), and its process ends
    /// with it. Counted until then, one page more than needed would sleep.
    ///
    /// And the websites of the side panels, which are in no tab: one up
    /// beside the page keeps its process, one kept since its panel closed may
    /// go like a tab, used when the panel closed (SidePanelPages.putAway).
    private static func open(_ weigh: @MainActor (pid_t) -> UInt64) -> [Page] {
        let tabs = self.tabs, panels = SidePanelPages.shared
        let websites = Browsers.all.flatMap { browser in
            panels.sites(in: browser).compactMap { web -> Page? in
                guard let pid = Stuck.process(of: web) else { return nil }
                let closed = panels.kept(in: browser).flatMap { $0.web === web ? $0.since : nil }
                return Page(pid: pid, bytes: weigh(pid), used: closed ?? .distantFuture,
                            kept: closed == nil || browser.busy(web) != nil)
            }
        }
        return websites + Web.pages.allObjects.compactMap { web in
            guard web.navigationDelegate != nil, let pid = Stuck.process(of: web) else { return nil }
            guard let (browser, tab) = tabs[ObjectIdentifier(web)] else {
                return Page(pid: pid, bytes: weigh(pid), used: .distantFuture, kept: true)
            }
            return Page(pid: pid, bytes: weigh(pid), used: used(tab), kept: keeps(tab, in: browser),
                        paused: !browser.leftLongEnough(tab, recent))
        }
    }

    /// The tabs holding a page, in every window and space, by its view. Not a
    /// pop-up window's: those never slept on their own.
    private static var tabs: [ObjectIdentifier: (browser: Browser, tab: Tab)] {
        var found: [ObjectIdentifier: (browser: Browser, tab: Tab)] = [:]
        for browser in Browsers.all where !browser.isPopup {
            for tab in browser.tabs + browser.parkedTabs + browser.leftPages {
                if let web = tab.built { found[ObjectIdentifier(web)] = (browser, tab) }
            }
        }
        return found
    }

    /// When a page was last used: looked at, or heard. Music paused a minute
    /// ago from the foot of the sidebar was in use until then.
    private static func used(_ tab: Tab) -> Date { max(tab.touched, tab.lastHeard ?? .distantPast) }

    private static func leftAlone(_ tab: Tab) -> Bool { Date().timeIntervalSince(used(tab)) >= recent }

    /// Whether something keeps a page awake whatever the total: what does for
    /// Put to Sleep, an agent at work in it (your dev server's tab, which it
    /// is refused once asleep), or being an extension's own page, whose
    /// process is the extension's and wouldn't end with it (as in Stuck).
    private static func keeps(_ tab: Tab, in browser: Browser) -> Bool {
        if browser.awake(because: tab, byHand: true) != nil { return true }
        if tab.agentWorking || AgentControl.shared.lined.contains(tab.id) { return true }
        if #available(macOS 15.4, *), let web = tab.built { return Extensions.ownsPages(web.configuration.userContentController) }
        return false
    }

    /// Every tab of a process put to sleep, the one used longest ago first,
    /// up to one that stays awake after all.
    private static func sleep(_ pid: pid_t) async {
        // A side panel's website, with a process of its own and no tab.
        if let browser = Browsers.all.first(where: { SidePanelPages.shared.kept(in: $0).flatMap { Stuck.process(of: $0.web) } == pid }) {
            _ = await answer { SidePanelPages.shared.letKeptGo(in: browser, done: $0) }
            return
        }
        let going = tabs.values
            .filter { $0.tab.built.flatMap(Stuck.process(of:)) == pid }
            .sorted { used($0.tab) < used($1.tab) }
        // Something typed in one keeps them all, so that is asked before the
        // first goes: asleep beside it, the others would have freed nothing.
        // A page that doesn't say may hold something.
        if going.count > 1 {
            for (_, tab) in going {
                guard await answer({ tab.unsaved($0) }) == false else { return }
            }
            // Asking took a moment, and any of them may be in use by now.
            guard going.allSatisfy({ leftAlone($0.tab) && !keeps($0.tab, in: $0.browser) }) else { return }
        }
        for (browser, tab) in going {
            // Longer than for a question: a slow page is waited for, or the
            // one after it would go as well. Given up on, it stays awake when
            // it answers after all: another has gone in its place by then.
            var waiting = true
            _ = await answer(within: 15) { done in
                browser.sleep(tab, byHand: true, done: done) { waiting && leftAlone(tab) && !keeps(tab, in: browser) }
            }
            waiting = false
            // The tab rather than the answer: the clock may have been putting
            // it to sleep already, and then the answer says something else.
            guard tab.asleep else { return }
        }
    }

    /// What `ask` is answered, nil once a page has said nothing for `seconds`,
    /// so one that never answers doesn't hold up the rest for good.
    private static func answer<T>(within seconds: TimeInterval = 3, _ ask: (@escaping (T) -> Void) -> Void) async -> T? {
        await withCheckedContinuation { done in
            var said = false
            let once: (T?) -> Void = { answer in
                guard !said else { return }
                said = true
                done.resume(returning: answer)
            }
            ask { once($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { once(nil) }
        }
    }
}
