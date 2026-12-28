import AppKit
import WebKit

// Help › Report a Slow Page….
//
// A page that is slow for one person is seldom slow for the one who has to
// fix it, and "it's slow" says nothing they could start from. So Lun
// measures it where it is slow, once, when it is asked to: ten seconds of
// the page as it is being used, then the same address in a plain page to
// compare with (PlainPage), and all of it on a sheet to read
// (SlowReport, Report). Nothing is kept and nothing is sent, and until it is
// asked for none of this runs.

@MainActor
final class SlowPage {
    nonisolated static let seconds = 10
    static let title = "Report a Slow Page"

    /// The one being measured. One at a time: two would measure each other.
    private(set) static var now: SlowPage?

    // MARK: - asking

    /// The menu's: the page in front, a small window's own while it has the
    /// keys, and a peek's while it is over the tab.
    static func ask() {
        if let now { return now.sayAgain() }
        let little = LittleWindow.owning(NSApp.keyWindow)
        guard let window = little?.window ?? Feedback.asking else { return }
        let browser = Browsers.all.first { $0.window === window } ?? Browsers.acting
        let tab = little?.tab ?? (browser.peekInFront ? browser.peekTab : browser.active)
        if let why = refusal(tab) {
            Question(title, detail: why, confirm: "OK", cancel: nil).ask(over: window) { _ in }
            return
        }
        guard let tab else { return }
        question(comparing: tab.arrivedByGET).ask(over: window) { [weak tab, weak window] ok in
            guard ok, now == nil, let tab, let window, refusal(tab) == nil else { return }
            let measuring = SlowPage(tab, over: window, in: browser)
            now = measuring
            Task {
                await measuring.run()
                if now === measuring { now = nil }
            }
        }
    }

    static func question(comparing: Bool) -> Question {
        Question(title,
                 detail: "Lun measures this page for ten seconds. Do what is slow while it does. "
                     + (comparing ? "It then opens the same address once more, out of sight and signed out, to compare. " : "")
                     + "You get to read the report. Nothing is sent.",
                 confirm: "Start")
    }

    /// Why there is nothing here to measure, in words for whoever asked; nil
    /// when there is.
    static func refusal(_ tab: Tab?) -> String? {
        guard let tab, !tab.isBlank, tab.page == nil else {
            return "There is no website in this tab. Go to the page that is slow, and choose this again."
        }
        guard let scheme = (tab.pageAddress ?? tab.address)?.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return "Only a page from a website can be measured, and this one isn't."
        }
        guard tab.failure == nil else {
            return "This page didn't load, so there is nothing to measure. Send Feedback, also in the Help menu, is the place for that."
        }
        guard !tab.asleep, tab.committed != nil, let web = tab.built, Stuck.process(of: web) != nil else {
            return "This page hasn't loaded yet. Wait until some of it shows, and choose this again."
        }
        return nil
    }

    // MARK: - measuring

    private let tab: Tab
    /// Not kept: a tab closed meanwhile lets its page go as ever (#1806).
    private weak var web: PageView?
    private weak var window: NSWindow?
    private weak var browser: Browser?
    private let pid: pid_t
    private let host: String?
    private var samples: [SampleRun] = []
    private var line: String?

    private init(_ tab: Tab, over window: NSWindow, in browser: Browser) {
        self.tab = tab
        self.window = window
        self.browser = browser
        web = tab.built
        pid = tab.built.flatMap(Stuck.process) ?? 0
        host = tab.committed?.host()
    }

    private func run() async {
        guard let web else { return }
        let graphics = Self.graphics(of: web), network = SessionCookies.networkProcess(of: tab.store)
        let pids = [pid, getpid(), graphics, network]
        var report = Self.told(of: tab, in: browser)
        report.sharing = max(0, Web.pages.allObjects.filter { Stuck.process(of: $0) == pid }.count - 1)

        say("Measuring for ten seconds. Do what is slow now.", for: TimeInterval(Self.seconds))
        let page = SampleRun(pid, seconds: Self.seconds), own = SampleRun(getpid(), seconds: Self.seconds)
        samples = [page, own]
        let before = pids.map(Reading.init), began = Date()
        async let seen = page.result()
        async let ourselves = own.result(own: ProcessInfo.processInfo.processName)
        async let frames = Self.frames(of: web, for: TimeInterval(Self.seconds))
        // Looked at twice a second, for a page that goes away meanwhile.
        while Date().timeIntervalSince(began) < TimeInterval(Self.seconds) {
            guard here else { return stop() }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let time = Date().timeIntervalSince(began)
        let used = zip(pids, before).map { $1.use(until: Reading($0), over: time) }
        report.page = used[0]
        report.lun = used[1]
        report.graphics = graphics > 0 ? used[2] : nil
        report.network = network > 0 ? used[3] : nil
        report.frames = await frames
        guard here else { return stop() }
        let again = tab.arrivedByGET ? tab.committed : nil
        say(again == nil ? "Measured. Writing the report…" : "Measured. Comparing with a plain page…", for: 30)
        report.load = await Self.load(of: web)
        // A process that is stuck can keep `sample` at it for longer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { page.stop(); own.stop() }
        report.pageSample = await seen
        report.lunSample = await ourselves

        // Only once the page has been measured: it would have shared the
        // Mac, and the network, with this one. And only once `sample` has
        // let go of Lun: whatever Lun loads meanwhile, as a first page may,
        // it waits for `sample` to hear of.
        if let again {
            let size = web.bounds.size
            report.plain = await PlainPage.time(again, as: tab, size: size.width > 0 && size.height > 0 ? size : NSSize(width: 1280, height: 800))
        } else {
            report.plain = .form
        }
        await Self.pauseInTyping()
        hush()
        // The window went meanwhile: nowhere to read it, so there is none.
        guard standing, let window else { return }
        report.report().show(over: window)
    }

    /// The sheet comes up a while after it was asked for, and takes the
    /// keys: not in the middle of a word, where a Return meant for the page
    /// would answer it.
    private static func pauseInTyping() async {
        for _ in 0..<20 where CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 1 {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Its window is still one of Lun's, hidden or put in the Dock too.
    private var standing: Bool {
        guard let window else { return false }
        return Browsers.all.contains { $0.window === window } || LittleWindow.owning(window) != nil
    }

    /// The page is still the one that was asked about: in its tab, on its
    /// site, in the same process.
    private var here: Bool {
        guard let web, tab.built === web, standing else { return false }
        return Stuck.process(of: web) == pid && tab.committed?.host() == host
    }

    /// Given up on, and said if there is still somebody to say it to.
    private func stop() {
        Self.now = nil
        samples.forEach { $0.stop() }
        hush()
        if standing, tab.built != nil { say("Stopped measuring, as the page went away", for: 3) }
    }

    /// What its lines are about: each takes the place of the one before it.
    private static let about = "slow page"

    private func say(_ text: String, for time: TimeInterval) {
        line = text
        if let little = LittleWindow.holding(tab.id) { little.say(text, for: time) } else { browser?.announce(text, about: Self.about, stay: time) }
    }

    /// Asked for again meanwhile: it is still at it.
    private func sayAgain() {
        if let line { say(line, for: TimeInterval(Self.seconds)) }
    }

    private func hush() {
        guard let line else { return }
        LittleWindow.holding(tab.id)?.takeBack(line)
        browser?.takeBack(about: Self.about)
        self.line = nil
    }

    // MARK: - what is known without measuring

    /// This Mac, and what Lun does on this site.
    static func told(of tab: Tab, in browser: Browser?) -> SlowReport {
        let url = tab.committed, info = ProcessInfo.processInfo, shield = Shield.shared
        var report = SlowReport(version: Updater.version, build: Updater.build, system: Machine.system, chip: Machine.chip,
                                lowPower: info.isLowPowerModeEnabled, heat: info.thermalState,
                                site: SlowReport.site(url, private: tab.shy, names: Machine.names))
        report.blocker = !shield.enabled ? .off : browser.map { shield.isPaused(on: $0.curtain.host(of: url)) } == true ? .offHere
            : shield.trouble != nil ? .broken : .on
        if #available(macOS 15.4, *), let url { report.extensions = extensions(on: tab, at: url) }
        report.seconds = seconds
        report.screen = (tab.built?.window?.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60
        report.most = FrameRate.fast ? report.screen : min(60, report.screen)
        return report
    }

    /// Those let onto this page now, by "Runs on" or a click there, and into
    /// a private tab only if let into those; not all that are on.
    @available(macOS 15.4, *)
    private static func extensions(on tab: Tab, at url: URL) -> [String] {
        let owner = tab.extensionOwner
        return owner.installed.filter { item in
            guard item.enabled, let context = owner.contexts[item.id] else { return false }
            return owner.seen(tab, for: context) && context.hasAccess(to: url)
        }.map(\.name)
    }

    /// The process that draws every page; one for all of them.
    private static func graphics(of web: WKWebView) -> pid_t {
        let key = "_gpuProcessIdentifier"
        guard web.responds(to: NSSelectorFromString(key)) else { return 0 }
        return pid_t(web.value(forKey: key) as? Int ?? 0)
    }

    // MARK: - reading

    /// What a process has used so far, and holds now.
    @MainActor private struct Reading {
        let cpu: UInt64?
        let memory: UInt64?

        init(_ pid: pid_t) {
            cpu = pid > 0 ? Stuck.cpu(pid) : nil
            memory = pid > 0 ? Heavy.footprint(pid) : nil
        }

        func use(until end: Reading, over time: TimeInterval) -> SlowReport.Use {
            var use = SlowReport.Use(memory: end.memory)
            if let cpu, let then = end.cpu, then >= cpu, time > 0 { use.cpu = Double(then - cpu) / 1e9 / time }
            if let memory, let now = end.memory { use.grown = Int64(clamping: now) - Int64(clamping: memory) }
            return use
        }
    }

    /// The page's own frames counted, in Lun's world, where the page sees
    /// nothing of it. WebKit has no word for a long task as Chrome has, so
    /// what one does is counted: a frame that came late.
    private static let counting = """
        return await new Promise(function (done) {
          var first = 0, last = 0, frames = 0, longest = 0, stops = 0, slowest = -1, over = false, heard = null;
          var hidden = document.visibilityState !== 'visible';
          function look() { if (document.visibilityState !== 'visible') hidden = true; }
          function gap(ms) { if (ms > longest) longest = ms; if (ms > 50) stops++; }
          document.addEventListener('visibilitychange', look);
          try {
            if (PerformanceObserver.supportedEntryTypes.indexOf('event') >= 0) {
              slowest = 0;
              heard = new PerformanceObserver(function (list) {
                list.getEntries().forEach(function (e) { if (e.duration > slowest) slowest = e.duration; });
              });
              heard.observe({ type: 'event', durationThreshold: 16 });
            }
          } catch (e) {}
          function frame(t) {
            if (over) return;
            if (first) { frames++; gap(t - last); } else first = t;
            last = t;
            requestAnimationFrame(frame);
          }
          requestAnimationFrame(frame);
          setTimeout(function () {
            over = true;
            var now = performance.now();
            if (first && now - last > 50) gap(now - last);
            document.removeEventListener('visibilitychange', look);
            if (heard) heard.disconnect();
            done({ frames: frames, time: first ? now - first : 0, longest: longest, stops: stops, slowest: slowest, hidden: hidden });
          }, time);
        });
        """

    private static func frames(of web: WKWebView, for time: TimeInterval) async -> SlowReport.Frames {
        let answer = await answer(within: time + 1.5) { done in
            web.callAsyncJavaScript(counting, arguments: ["time": time * 1000 - 200], in: nil, in: Web.world) { result in
                done((try? result.get()) ?? NSNull())
            }
        }
        guard let answer else { return .silent }
        return frames(answer)
    }

    /// The page's answer, read; anything else is a page that was loaded
    /// again, and its script gone with it.
    static func frames(_ answer: Any) -> SlowReport.Frames {
        guard let said = answer as? [String: Any] else { return .left }
        func number(_ key: String) -> Double { (said[key] as? NSNumber)?.doubleValue ?? 0 }
        guard said["hidden"] as? Bool == false, number("frames") > 0, number("time") > 0 else { return .outOfSight }
        let slowest = number("slowest")
        return .counted(Int(number("frames")), time: number("time") / 1000, longest: number("longest") / 1000, stops: Int(number("stops")),
                        slowest: slowest > 0 ? slowest / 1000 : nil)
    }

    /// How a page's load went, as WebKit tells it; nil from a page that
    /// gives no answer.
    static func load(of web: WKWebView) async -> SlowReport.Load? {
        let answer = await answer(within: 1.5) { done in
            web.evaluateJavaScript("""
                (function () {
                  var at = performance.getEntriesByType('navigation')[0];
                  return at ? [at.responseStart, at.domContentLoadedEventEnd, at.loadEventEnd] : null;
                })()
                """, in: nil, in: Web.world) { result in done((try? result.get()) ?? NSNull()) }
        }
        guard let times = (answer as? [NSNumber])?.map(\.doubleValue), times.count == 3 else { return nil }
        // Nought is WebKit's "not yet".
        let at = times.map { $0 > 0 ? $0 / 1000 : nil }
        return .init(first: at[0], ready: at[1], done: at[2])
    }

    /// What a page answers, or nil when it hasn't in time: a page that is
    /// stuck never does.
    private static func answer(within time: TimeInterval, _ ask: (@escaping @MainActor (Any) -> Void) -> Void) async -> Any? {
        await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
            var answered = false
            let once: @MainActor (Any?) -> Void = { value in
                guard !answered else { return }
                answered = true
                done.resume(returning: value)
            }
            ask { once($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + time) { MainActor.assumeIsolated { once(nil) } }
        }
    }
}
