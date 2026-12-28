import AppKit
import WebKit

// Tabs you aren't using, put to sleep.
//
// A page open in a tab keeps its whole content process — a hundred to three
// hundred megabytes, running its timers, holding its sockets — for as long as
// the tab exists. Twenty tabs is two or three gigabytes spent on the nineteen
// nobody is looking at. So a tab left alone for half an hour gives its page
// back, and keeps what it takes to come back exactly where it was: its
// history, its scroll position, and a picture to show while the page is
// rebuilt underneath (see Tab.sleep).
//
// Some tabs never sleep, because waking them couldn't give back what they
// were doing: the one on screen, pinned tabs (those are put down by hand,
// with ⌘W), a tab playing sound, on a call, sending a download, holding its
// video out in the little window, or holding something typed and not sent.
// A pin stays awake only in the space on screen: in a space you aren't in it
// sleeps after the same wait as the tabs beside it, unless its site may send
// notifications, which a page asleep couldn't (#569). Five spaces of five
// pins was twenty-five pages that never let go. Put to Sleep reaches one in
// the space on screen too (#399), and so does the ceiling below; the clock
// never does.
//
// With the last window closed and the app still running, there is nothing
// on screen to wait for: the tabs the same rules let go sleep at once (see
// sleepShut), one after another, and the ones on screen wake when the
// window comes back.
//
// Half an hour is Normal. Settings › Tabs › How soon tabs sleep makes it
// two hours (Later) or ten minutes (Sooner).
//
// In Low Power Mode, with Settings › General › Save power in Low Power Mode
// turned on, the wait is never longer than Sooner's ten minutes: a page asleep
// runs no timers and wakes no processor. A Mac that is only hot keeps the pace
// chosen. The look reads the wait each time, so it follows the switch at once.
//
// When macOS says memory is short, the wait shrinks, whatever was chosen: to
// five minutes on a warning, to nothing when it is critical, for as long as
// it says so (Pressure), and the pages holding most go first. A page holding
// a great deal waits five minutes at any time (Heavy).
//
// None of that bounds what they hold together: enough pages used within the
// wait, or pinned in the space on screen, are more than the Mac has. So all
// of them share a ceiling, half of the Mac's memory or a quarter with 8 GB or
// less, and past it the page used longest ago sleeps, pins too, until the
// rest fit (PageLimit). What never sleeps for any other reason doesn't then.
//
// A page an agent left open signed in as you (AgentDone) is a tab out of
// sight too, in no row: it sleeps by the same clock, counted from when the
// agent went or you last looked at it in the stage, and wakes when you pick
// it there. An agent let go after five idle minutes left a Figma file
// holding seven gigabytes for as long as its Done stayed in the column.
//
// A page that played sound and was paused, a track on SoundCloud or a
// podcast, waits at least Later's two hours from when it was last heard:
// woken, its page starts again and the player is back at the start of the
// track. Memory running short doesn't wait for it, and past the ceiling it
// goes after every other page.

/// How soon tabs sleep, as chosen in Settings. Three levels rather than
/// numbers: what someone decides is how much a waking tab bothers them, not
/// how many minutes.
enum SleepPace: String, CaseIterable, Identifiable {
    case later, normal, sooner

    nonisolated static let key = "tabs.sleep.pace"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .later: return "Later"
        case .normal: return "Normal"
        case .sooner: return "Sooner"
        }
    }

    /// Away this long, a tab sleeps.
    var wait: TimeInterval {
        switch self {
        case .later: return 2 * 60 * 60
        case .normal: return 30 * 60
        case .sooner: return 10 * 60
        }
    }

    /// What the line in Settings says under the choice.
    var detail: String {
        switch self {
        case .later: return "After two hours away."
        case .normal: return "After half an hour away."
        case .sooner: return "After ten minutes away."
        }
    }

    /// The one chosen, Normal until someone chooses.
    nonisolated static var chosen: SleepPace {
        Store.settings.string(forKey: key).flatMap(SleepPace.init) ?? .normal
    }
}

extension Browser {
    /// How long a tab has to go without being looked at: the chosen pace's
    /// wait, no longer than Sooner's in Low Power Mode when the switch for it
    /// is on, or `sleep.after` in seconds, for the bench and the measurements.
    static var sleepAfter: TimeInterval {
        let set = Store.settings.double(forKey: "sleep.after")
        if set > 0 { return set }
        let wait = SleepPace.chosen.wait
        return Motion.savingPower ? min(wait, SleepPace.sooner.wait) : wait
    }

    /// Started once, at launch. The same look closes the tabs left alone
    /// longest, when tabs close themselves (see Closing.swift), and lets go
    /// of the website kept since the side panel closed (SidePanel.swift).
    func watchForSleep() {
        let every = min(60, max(5, Browser.sleepAfter / 4))
        let timer = Timer(timeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleepIdle()
                self?.closeLeftAlone()
                self?.letPanelPageGo()
            }
        }
        timer.tolerance = every / 4
        RunLoop.main.add(timer, forMode: .common)
        dozing = timer

        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                // At once, rather than at the next look: the look after it
                // asks the kernel itself (Pressure.now).
                guard let self, let event = self.pressure?.data else { return }
                let pressure: Pressure = event.contains(.critical) ? .critical : .warning
                self.sleepIdle(pressure: pressure)
                self.letPanelPageGo(pressure: pressure)
            }
        }
        source.resume()
        pressure = source

        // What all the pages hold together, one look for every window.
        PageLimit.watch()
    }

    /// Every tab that has gone long enough without being looked at, the one
    /// left longest first; short of memory, the one holding most first.
    /// `within`, for the bench and the tests: that wait for every tab, as
    /// under pressure.
    func sleepIdle(within given: TimeInterval? = nil, pressure: Pressure = .now) {
        guard prefs.sleepsTabs else { return }
        let pressed = given != nil || pressure != .normal
        let idle = idleTabs(within: given, pressure: pressure)
        let waits = Dictionary(idle.map { ($0.tab.id, $0.wait) }, uniquingKeysWith: { first, _ in first })
        // Looked at since the list was made, while the ones before it slept:
        // not idle any more.
        sleepInTurn(idle.map { $0.tab }) { [weak self] tab in
            guard let wait = waits[tab.id] else { return false }
            return self?.leftLongEnough(tab, wait, pressed: pressed) == true
        }
    }

    /// The tabs `sleepIdle` asks to sleep, in the order it asks them, each
    /// with the wait it was held to: the pace chosen, the pressure's while
    /// memory is short, and five minutes for a page holding a great deal
    /// (Heavy), whichever is shortest.
    func idleTabs(within given: TimeInterval? = nil, pressure: Pressure = .now,
                  now: Date = Date()) -> [(tab: Tab, wait: TimeInterval, weight: UInt64)] {
        let pressed = given != nil || pressure != .normal
        let line = Heavy.line()
        // The rows of the other spaces too: parked is not the same as used.
        var idle: [(tab: Tab, wait: TimeInterval, weight: UInt64)] = []
        for tab in tabs + parkedTabs + leftPages + allPeekPages where awake(because: tab) == nil {
            let weight = Heavy.weight(of: tab) ?? 0
            let wait = given ?? Browser.sleepWait(chosen: Browser.sleepAfter, pressure: pressure, heavy: weight >= line)
            if leftLongEnough(tab, wait, pressed: pressed, now: now) { idle.append((tab, wait, weight)) }
        }
        // One at a time (sleepInTurn), so the order is what comes back
        // first: with memory short, the most of it.
        return pressed
            ? idle.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.tab.touched < $1.tab.touched }
            : idle.sorted { $0.tab.touched < $1.tab.touched }
    }

    /// How long a tab waits out of sight before it sleeps: the wait chosen,
    /// no longer than the pressure's while memory is short, nor than
    /// Heavy's for a page holding a great deal.
    static func sleepWait(chosen: TimeInterval, pressure: Pressure, heavy: Bool) -> TimeInterval {
        min(chosen, pressure.wait ?? chosen, heavy ? Heavy.wait : chosen)
    }

    /// One after another, not all at once: each is pictured at the screen's
    /// pixels first, and every idle tab pictured together asked for most
    /// memory in the very moment there was least (under memory pressure, and
    /// as the last window closed: #1411). There is one line for both, and a
    /// tab already in it isn't added again. `wanted` is asked when a tab's
    /// turn comes and until its page is let go: no longer true, it stays
    /// awake. A page that never answers holds up the rest for a moment at
    /// most.
    private func sleepInTurn(_ asked: [Tab], while wanted: @escaping (Tab) -> Bool) {
        sleepLine.removeAll { !$0.wanted($0.tab) }
        let inLine = Set(sleepLine.map(\.tab.id))
        sleepLine += asked.filter { !inLine.contains($0.id) }.map { ($0, wanted) }
        if !sleepLineMoves { sleepNext() }
    }

    private func sleepNext() {
        while !sleepLine.isEmpty {
            let (tab, wanted) = sleepLine.removeFirst()
            guard wanted(tab) else { continue }
            sleepLineMoves = true
            var moved = false
            let onward = { [weak self] in
                guard !moved else { return }
                moved = true
                self?.sleepNext()
            }
            sleep(tab, done: { _ in onward() }, while: { wanted(tab) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { onward() }
            return
        }
        sleepLineMoves = false
    }

    /// Whether a tab has been left long enough to sleep: `wait` since it
    /// was last looked at, and, for a page whose sound played this visit,
    /// at least Later's wait since it was last heard, so a track paused
    /// mid-way is still where it was when you come back. Under memory
    /// pressure (`pressed`) the look alone counts.
    func leftLongEnough(_ tab: Tab, _ wait: TimeInterval, pressed: Bool = false, now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(tab.touched) >= wait else { return false }
        guard !pressed, let heard = tab.lastHeard else { return true }
        return now.timeIntervalSince(heard) >= max(wait, SleepPace.later.wait)
    }

    /// The last window closed with the app running (Browsers.closing):
    /// the sound its tabs play stops, as closing the window stops it in
    /// Safari and Chrome (#540). A playing tab is kept awake, so a video
    /// went on with no window to show it. One still on screen, floated out
    /// or in a small window, plays on, and so does a call or a screen
    /// recording. The tabs it paused, for the caller and the tests.
    @discardableResult
    func hushShut() -> [Tab] {
        guard shut else { return [] }
        let hushed = (tabs + parkedTabs).filter(hushesOnShut)
        // An empty handler, not nil: see Tab.discard (#1031).
        for tab in hushed { tab.built?.pauseAllMediaPlayback {} }
        return hushed
    }

    /// Whether closing the last window stops this tab's sound (hushShut).
    func hushesOnShut(_ tab: Tab) -> Bool {
        guard tab.noisy, LittleWindow.holding(tab.id) == nil else { return false }
        if tab.floating || floating == tab.id || pictured == tab.id { return false }
        if let web = tab.built {
            if web.cameraCaptureState != .none || web.microphoneCaptureState != .none { return false }
            if #available(macOS 15.4, *), ExtensionCapture.screen(web) { return false }
        }
        return true
    }

    /// The last window closed with the app running (Browsers.closing):
    /// nothing is on screen any more, so every tab the rules here let go
    /// sleeps now rather than half an hour on, as Safari and Chrome close
    /// theirs. The tabs stay, with their history, place and picture, for
    /// the window that comes back (see `shut`). One playing sound, on a
    /// call, downloading, with its video out or holding something typed
    /// stays awake, as it would at any other time. A page still loading is
    /// looked at once more a little later. The one left longest goes first,
    /// and the window back stops the rest.
    func sleepShut(again: Bool = true) {
        guard prefs.sleepsTabs, shut else { return }
        let all = tabs + parkedTabs + allPeekPages
        sleepInTurn(all.filter { awake(because: $0) == nil }.sorted { $0.touched < $1.touched }) { [weak self] _ in
            self?.shut == true
        }
        guard again, all.contains(where: { awake(because: $0) == "still loading" }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.sleepShut(again: false) }
    }

    /// The window back after `sleepShut`: the tabs it shows wake, the others
    /// wait to be looked at, as after a launch.
    func wakeShown() {
        for tab in tabs where visibleTabIDs.contains(tab.id) { _ = tab.wake() }
        if peekInFront { _ = peekTab?.wake() }
    }

    /// Why a tab has to stay awake — nil when nothing keeps it. The clock is
    /// the caller's business; this is everything else. `leaving`: the tab is
    /// about to be gone from, and being on screen doesn't count. `byHand`,
    /// for Put to Sleep and the ceiling (PageLimit): a pin in the space on
    /// screen goes to sleep too, in its place in the row, as a pin in another
    /// space does (#399); the clock still leaves it alone.
    func awake(because tab: Tab, leaving: Bool = false, byHand: Bool = false) -> String? {
        // With the last window closed (`shut`) nothing is on screen.
        if !shut, !leaving, visibleTabIDs.contains(tab.id) { return "on screen" }
        // A peek is in no row; one waiting on its tab sleeps as a tab does.
        if !shut, tab === peekTab, peekInFront { return "on screen" }
        // A page an agent left: on screen while you watch it in the stage.
        let left = leftByAgent(tab)
        if left, AgentLab.shared.hosted === tab || AgentWatch.shared.shown(tab.id) { return "on screen" }
        if tab.pin != nil, let kept = pinKept(tab) {
            // By hand, only a site that may notify keeps it, as elsewhere.
            if !(byHand && kept == "pinned") { return kept }
            if mayNotify(tab) { return "pinned, and its site may send notifications" }
        }
        if tab.bench, !left { return "a bench tab" }
        if tab.isBlank { return "blank" }
        if tab.asleep { return "already asleep" }
        guard tab.built != nil else { return "no page" }
        if tab.loading { return "still loading" }
        return busy(tab)
    }

    /// The pages agents left open here signed in as you, each under its
    /// Done (AgentDone): nobody works in them any more, and they are in no
    /// row to be looked at.
    var leftPages: [Tab] { AgentDone.shared.dones(in: self).flatMap(\.left) }

    /// Whether a tab is one of them.
    func leftByAgent(_ tab: Tab) -> Bool {
        tab.asYou && AgentDone.shared.dones(in: self).contains { $0.pages.contains(tab.id) }
    }

    /// Tabs › Put to Sleep: the tab in front let go of, as its own menu's
    /// Put to Sleep does for a tab out of sight (#312). The tab on screen
    /// never sleeps, so this goes first to the tab you were on before, as a
    /// quick ⌃Tab does, and then lets the one left go.
    func sleepFront() {
        guard let (tab, back) = frontSleep else { return }
        select(back)
        sleep(tab, byHand: true) { [weak self] outcome in
            if outcome != "asleep" { self?.announce("Stays awake: \(outcome)") }
        }
    }

    /// The tab in front and the one Put to Sleep goes to first: the second
    /// of ⌃Tab's cards, or the first after a pair on screen. Nil with no
    /// other tab to go to, or with something besides being looked at that
    /// keeps the tab in front awake — gone from for nothing, otherwise.
    var frontSleep: (tab: Tab, back: Tab)? {
        guard let tab = active, awake(because: tab, leaving: true, byHand: true) == nil else { return nil }
        let shown = visibleTabIDs
        guard let id = switcherPlanet.first(where: { !shown.contains($0) }),
              let back = tabs.first(where: { $0.id == id }) else { return nil }
        return (tab, back)
    }

    /// Reasons that need no saying in a tab's menu: the tab is the one
    /// looked at, or about to be something else.
    private static let plainlyAwake: Set<String> = ["on screen", "still loading"]

    /// The line a tab's menu has under Put to Sleep while the tab is kept
    /// awake: "Awake: playing sound". A tab that never sleeps looks like a
    /// fault unless something says why. Nothing for a tab with no page to
    /// let go of (blank, asleep already, never loaded), the one on screen,
    /// or one free to sleep. Something typed and not sent, or storage that
    /// can't be kept, is only known once the page has been asked, on the way
    /// to sleep (see `sleep`).
    func awakeLine(for tab: Tab) -> String? {
        guard !tab.bench, !tab.isBlank, !tab.asleep, tab.built != nil else { return nil }
        guard let reason = awake(because: tab) else {
            if tab.holdsTyped { return "Awake: \(Browser.typedReason)" }
            return tab.holdsUnkept ? "Awake: \(Browser.unkeptReason)" : nil
        }
        return Browser.plainlyAwake.contains(reason) ? nil : "Awake: \(reason)"
    }

    /// What `sleep` answers for a page with something typed and not sent.
    static let typedReason = "holding something typed"
    /// And for one whose sessionStorage WebKit wouldn't hand over, or that
    /// holds more of it than is kept (KeptSession).
    static let unkeptReason = "holding data sleep would lose"

    func keepsAwake(_ tab: Tab) -> Bool {
        guard prefs.keepsSitesAwake, let host = tab.awakeHost else { return false }
        return (tab.shy ? tab.awakeSites : prefs.awakeSites).contains(host)
    }

    func keepAwake(_ on: Bool, for tab: Tab) {
        guard let host = tab.awakeHost else { return }
        if tab.shy {
            if on { tab.awakeSites.insert(host) } else { tab.awakeSites.remove(host) }
        } else {
            if on { prefs.awakeSites.insert(host) } else { prefs.awakeSites.remove(host) }
        }
    }

    /// Why a pin stays awake: always in the space on screen; in one you
    /// aren't in, or with the last window closed, only while its site may
    /// send notifications.
    private func pinKept(_ tab: Tab) -> String? {
        guard shut || parked.values.contains(where: { $0.tabs.contains { $0 === tab } }) else { return "pinned" }
        return mayNotify(tab) ? "pinned, and its site may send notifications" : nil
    }

    /// Whether the site on the tab is allowed to send notifications (see
    /// Notifications.swift): answered yes, with notifications on in Settings.
    func mayNotify(_ tab: Tab) -> Bool {
        guard prefs.siteNotifications, !tab.shy, let url = tab.address,
              let scheme = url.scheme, let host = url.host(), !host.isEmpty else { return false }
        let site = Browser.origin(scheme, host, url.port ?? 0)
        return Store.settings.object(forKey: SiteNotifications.key(site)) as? Bool == true
    }

    /// What the page is in the middle of that letting it go would cut off:
    /// the part of staying awake that closing a tab asks too (Closing.swift).
    func busy(_ tab: Tab) -> String? {
        if DevToolsPackages.busy(tab) { return "a developer tool is open" }
        if keepsAwake(tab) { return "kept awake for this site" }
        if tab.noisy { return "playing sound" }
        if tab.floating || floating == tab.id || pictured == tab.id { return "its video is out" }
        if let web = tab.built, let reason = busy(web) { return reason }
        if heldDialogs[tab.id]?.isEmpty == false || paneQuestions.contains(where: { $0.tab == tab.id })
            || ShownQuestion.isUp(for: tab.id) {
            return "a question waiting"
        }
        // A sign-in window hands its answer back to the page that opened it.
        if let pair = activeSplit {
            if tabs.contains(where: { pair.contains($0.id) && $0.opener == tab.id }) {
                return "the page on screen came from it"
            }
        } else if active?.opener == tab.id {
            return "the page on screen came from it"
        }
        // One the site sized, as a sign-in's is, waits on this page wherever
        // it is: in a window of its own, whose browser isn't this one, or in
        // a tab behind the one you are looking at. Asleep, this page left it
        // with nobody to hand its answer to. Only those: a link opened in a
        // new tab has an opener here too, and needs nothing of it.
        let waits = { (other: Tab) in other.popup && other.opener == tab.id && other.built != nil }
        if Browsers.all.contains(where: { !$0.shut && ($0.tabs.contains(where: waits) || $0.parkedTabs.contains(where: waits)) }) {
            return "its pop-up is open"
        }
        return nil
    }

    /// The part of `busy` a page's view can say for itself, for one in no tab
    /// too: the side panel's website, kept since the panel closed.
    func busy(_ web: WKWebView) -> String? {
        if web.cameraCaptureState != .none || web.microphoneCaptureState != .none { return "on a call" }
        if #available(macOS 15.4, *), ExtensionCapture.screen(web) { return "recording the screen" }
        if downloading.contains(where: { $0.webView === web }) { return "downloading" }
        return nil
    }

    /// Asks the page whether it holds anything typed, pictures it, then lets
    /// it go — looking again at each step, since each takes a moment and you
    /// may have gone back to the tab in the meantime. `wanted`, for one
    /// asked for by the line (sleepInTurn): whether it still is.
    func sleep(_ tab: Tab, byHand: Bool = false, done: ((String) -> Void)? = nil, while wanted: @escaping () -> Bool = { true }) {
        let kept: (Browser, Tab) -> String? = { browser, tab in
            browser.awake(because: tab, byHand: byHand) ?? (wanted() ? nil : "not left alone any more")
        }
        if let reason = kept(self, tab) {
            done?(reason)
            return
        }
        let web = tab.built, document = tab.documentGeneration, touched = tab.touched
        tab.unsaved { [weak self, weak tab] typed in
            guard let self, let tab else { done?("gone"); return }
            tab.typedIn = typed ? tab.documentGeneration : nil
            if typed {
                done?(Browser.typedReason)
                return
            }
            if let reason = kept(self, tab) {
                done?(reason)
                return
            }
            tab.snapshot { [weak self, weak tab] picture in
                guard let self, let tab else { done?("gone"); return }
                if let reason = kept(self, tab) { done?(reason); return }
                KeptSession.capture(tab) { storage, lost in
                  // For this look only: the next one asks again.
                  tab.unkeptIn = lost ? document : nil
                  if lost { done?(Browser.unkeptReason); return }
                  KeptPlace.capture(tab) { place in
                    // A draft may have appeared while WebKit took the picture or read storage.
                    tab.unsaved { typed in
                        if tab.built !== web || tab.documentGeneration != document || tab.touched != touched {
                            done?("page changed")
                            return
                        }
                        if typed {
                            tab.typedIn = tab.documentGeneration
                            done?(Browser.typedReason)
                            return
                        }
                        if let reason = kept(self, tab) { done?(reason); return }
                        tab.sleep(picture: picture, session: storage, place: place)
                        done?("asleep")
                    }
                  }
                }
            }
        }
    }
}

// A tab keeps its sessionStorage through sleep.
//
// A sleeping tab's history and scroll come back with its view
// (`interactionState`), but the view made to wake it starts a new browsing
// session, and sessionStorage goes with the old one. Some sites keep a draft,
// a form half filled or a step of a checkout only there, so waking lost it.
//
// From macOS 26 WebKit hands a view's over whole (`fetchData`), for the next
// one to start with (`restoreData`): every site the tab has been to, the
// frames of other sites in its pages, and all a site may keep, 5 MB. Its
// network process holds it, so a page that hangs or has died is not asked,
// and no script runs in one. Before that there is no way from one view to
// the next, so the page's own is read as it falls asleep and written back as
// it wakes, before any of its scripts run: the page itself only, its frames
// lose theirs, and not past `cap`. That is done in Search's world, where a
// page can't stand in for the functions used, and storage is the same in
// every world.
//
// Not for a private tab, so nothing of one is held after its view goes. Held
// in memory only, never in the session file, and only until the woken page
// has it; a later page in the same tab never gets it, so nothing the page
// cleared since comes back.
//
// A page WebKit won't hand it over for, or with more of it than `wholeCap`,
// stays awake: asleep, it would lose a draft or a checkout without a word.
@MainActor
enum KeptSession {
    /// What a sleeping tab holds of it.
    enum Kept {
        /// WebKit's own copy, for `restoreData` to take back.
        case whole(Data)
        /// The page's, as the script read it: `[origin, [[key, value], …]]` as JSON.
        case page(String)
    }

    /// Past this, what the script read isn't kept: about half a megabyte.
    static let cap = 512 * 1024
    /// And WebKit's copy: three sites' worth, each with all it may keep.
    /// Sleep is there to give memory back.
    static let wholeCap = 16 * 1024 * 1024
    /// How long a woken page waits for WebKit to take it back. A few
    /// milliseconds is usual; the page loads without it rather than not at all.
    static let limit: TimeInterval = 1

    /// The way of macOS 14 and 15, for the unit tests on a later one.
    static var scriptOnly = false
    /// WebKit's answers to `fetchData` and `restoreData`, for the unit tests
    /// to give or hold back.
    static var fetchInTest: ((@escaping @MainActor (Data?, Error?) -> Void) -> Void)?
    static var restoreInTest: ((Data, @escaping @MainActor (Error?) -> Void) -> Void)?

    private static let read = """
        (() => {
          try {
            const s = sessionStorage;
            if (!s.length) return null;
            const items = [];
            for (let i = 0; i < s.length; i++) { const k = s.key(i); items.push([k, s.getItem(k)]); }
            return JSON.stringify([location.origin, items]);
          } catch (e) { return null; }
        })()
        """

    /// Read before the tab's view goes. `lost`: WebKit has it and it can't be
    /// kept, so the page is to stay awake. Its network process answers for
    /// every kind of page, a blank one, a PDF and one that has died too, with
    /// an empty copy when there is nothing: only its own end is a refusal.
    /// Never by the script, which keeps what it can, as it always has.
    static func capture(_ tab: Tab, then: @escaping (_ kept: Kept?, _ lost: Bool) -> Void) {
        guard !tab.shy, let web = tab.built else { return then(nil, false) }
        if #available(macOS 26, *), !scriptOnly {
            func keep(_ data: Data?) {
                guard let data, data.count <= wholeCap else { return then(nil, true) }
                then(.whole(data), false)
            }
            fetch(from: web) { data, _ in
                if let data { return keep(data) }
                // Refused by a network process that had just ended; asked
                // again, WebKit starts another.
                fetch(from: web) { data, _ in keep(data) }
            }
            return
        }
        web.evaluateJavaScript(read, in: nil, in: Web.world) { result in
            let json = (try? result.get()) as? String
            then(json.flatMap { $0.utf8.count <= cap ? .page($0) : nil }, false)
        }
    }

    @available(macOS 26, *)
    private static func fetch(from view: WKWebView, then: @escaping @MainActor (Data?, Error?) -> Void) {
        if let fetchInTest { return fetchInTest(then) }
        view.fetchData(of: .sessionStorage, completionHandler: then)
    }

    /// WebKit's copy into the view made to wake the tab, and then `load`,
    /// its first navigation: at once when there is none to give back.
    static func bringBack(_ tab: Tab, into view: WKWebView, then load: @escaping @MainActor () -> Void) {
        guard #available(macOS 26, *), case .whole(let data)? = tab.sleepingSession, tab.built === view else { return load() }
        // The view's from here on, whatever it goes on to load.
        tab.sleepingSession = nil
        // Let go of once called: the timer below would hold the view with it.
        var next: (@MainActor () -> Void)? = load
        let go: @MainActor () -> Void = {
            let load = next
            next = nil
            load?()
        }
        restore(data, into: view) { error in
            guard error != nil, next != nil else { return go() }
            // Refused, as `capture` may be: asked once more.
            restore(data, into: view) { _ in go() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { MainActor.assumeIsolated { go() } }
    }

    @available(macOS 26, *)
    private static func restore(_ data: Data, into view: WKWebView, then: @escaping @MainActor (Error?) -> Void) {
        if let restoreInTest { return restoreInTest(data, then) }
        view.restoreData(data, completionHandler: then)
    }

    /// What the script read, for the woken tab's next document (Tab.arm),
    /// ahead of its scripts: only for the same origin, and only into a
    /// session that's still empty.
    static func script(for tab: Tab) -> String? {
        guard case .page(let json)? = tab.sleepingSession else { return nil }
        return """
            (() => {
              try {
                const [origin, items] = \(json);
                if (location.origin !== origin || sessionStorage.length) return;
                for (const [k, v] of items) sessionStorage.setItem(k, v);
              } catch (e) {}
            })();
            """
    }

    /// The woken page committed (Tab.didCommit): what is left of its copy
    /// goes, and the answer says the tab should arm again without the
    /// script. A blank page on the way there doesn't count.
    static func committed(_ tab: Tab) -> Bool {
        guard let kept = tab.sleepingSession, let url = tab.built?.url, url.absoluteString != "about:blank" else { return false }
        tab.sleepingSession = nil
        if case .page = kept { return true }
        return false
    }
}

// A tab wakes where it was, in a page that scrolls inside itself (idea 1149)
// and in one that draws its list late.
//
// The view made to wake a tab brings back the window's scroll with its
// history (`interactionState`), and nothing else. Google Docs, Sheets, Notion
// and most web apps keep the window still and scroll one big element of their
// own (Docs' .kix-appview-editor), so a long document woke at its top.
//
// So, as the page falls asleep, the largest element scrolled inside it leaves
// where it was and how to find it again: its id, or its place under the
// nearest ancestor that has one, and its tag and classes. The woken page looks
// for it from its start, for a few seconds, since an app draws it late, and
// puts it back there once it is tall enough. Only on the same address; never
// once the person has scrolled, clicked or typed; never once the page has
// moved the element itself; and only for the woken document, not a later one
// in the tab (dropped as it commits, like KeptSession). Held in memory only.
//
// With nothing scrolled inside the page, the window's own scroll is kept the
// same way. WebKit puts it back as the page loads, and gives up once it has:
// a feed or a single-page site that draws its list a moment later was still
// too short then, and woke at its top, or at what was its foot. The page's
// own choice stands here too: a place it scrolls to once it has drawn, its
// foot included, and the part its address names (#part).
@MainActor
enum KeptPlace {
    private static let read = """
        (() => {
          try {
            const view = innerWidth * innerHeight;
            let best = null, area = 0;
            const walk = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_ELEMENT);
            for (let el = walk.currentNode, n = 0; el && n < 60000; el = walk.nextNode(), n++) {
              if (el === document.body || el === document.documentElement) continue;
              // A reversed list scrolls up from zero, and a right-to-left box scrolls left.
              if (!el.scrollTop && !el.scrollLeft) continue;
              const a = el.clientWidth * el.clientHeight;
              if (a > area) { best = el; area = a; }
            }
            // Not a menu or a list off to the side: a quarter of the page at least.
            if (!best || area < view / 4) {
              const [x, y] = [Math.round(scrollX), Math.round(scrollY)];
              return x || y ? JSON.stringify([location.href, '', '', y, x]) : null;
            }
            const step = (el) => {
              let i = 1;
              for (let s = el.previousElementSibling; s; s = s.previousElementSibling) if (s.tagName === el.tagName) i++;
              return el.tagName.toLowerCase() + ':nth-of-type(' + i + ')';
            };
            const parts = [];
            let el = best;
            for (; el && el !== document.documentElement; el = el.parentElement) {
              if (el.id && document.querySelectorAll('#' + CSS.escape(el.id)).length === 1) {
                parts.unshift('#' + CSS.escape(el.id));
                break;
              }
              parts.unshift(step(el));
            }
            if (!el || el === document.documentElement) parts.unshift('html');
            const classes = [...best.classList].map((c) => '.' + CSS.escape(c)).join('');
            const like = classes ? best.tagName.toLowerCase() + classes : '';
            return JSON.stringify([location.href, parts.join(' > '), like, best.scrollTop, best.scrollLeft]);
          } catch (e) { return null; }
        })()
        """

    /// Read the page before its view goes: `[address, path, classes, top, left]`
    /// as JSON, with no path for the window's own scroll. A page that doesn't
    /// answer keeps nothing.
    static func capture(_ tab: Tab, then: @escaping (String?) -> Void) {
        guard let web = tab.built else { return then(nil) }
        web.evaluateJavaScript(read, in: nil, in: Web.world) { result in
            let json = (try? result.get()) as? String
            then(json.flatMap { $0.utf8.count <= 16 * 1024 ? $0 : nil })
        }
    }

    /// For the woken tab's next document (Tab.arm), from its start.
    static func script(for tab: Tab) -> String? {
        guard let json = tab.sleepingPlace else { return nil }
        return """
            (() => {
              try {
                const [href, path, like, top, left] = \(json);
                if (location.href !== href) return;
                let done = false, placed = null, timer = 0;
                const kinds = ['wheel', 'keydown', 'mousedown', 'pointerdown', 'touchstart'];
                const stop = () => {
                  done = true; clearInterval(timer);
                  for (const t of kinds) removeEventListener(t, person, true);
                };
                // The person's own, not one the page made up.
                const person = (e) => { if (e.isTrusted) stop(); };
                for (const t of kinds) addEventListener(t, person, true);
                // No path: the window's own scroll.
                const whole = !path, want = [top, left];
                const near = (a, b) => Math.abs(a - b) <= 1;
                // On the part its address names, the page's choice.
                const aimed = () => {
                  const part = location.hash.length > 1 && document.querySelector(':target');
                  if (!part) return false;
                  const y = part.getBoundingClientRect().top;
                  return y > -2 && y < innerHeight;
                };
                let short = '';
                const find = () => {
                  if (whole) return document.body && document.scrollingElement;
                  let el = null;
                  try { el = document.querySelector(path); } catch (e) {}
                  if (!el && like) { try { const all = document.querySelectorAll(like); if (all.length === 1) el = all[0]; } catch (e) {} }
                  return el;
                };
                const end = Date.now() + 8000;
                const look = () => {
                  if (done) return;
                  if (Date.now() > end) return stop();
                  const el = find();
                  if (!el) return;
                  const now = [el.scrollTop, el.scrollLeft];
                  const far = [el.scrollHeight - el.clientHeight, el.scrollWidth - el.clientWidth];
                  if (whole && !placed) {
                    // WebKit put it back already, or as far as a page still
                    // too short goes: its foot then, nobody's choice.
                    const there = (n, i) => near(n, want[i]);
                    const ends = (n, i) => far[i] < Math.abs(want[i]) && near(Math.abs(n), far[i]);
                    if (now.every(there)) placed = [...now];
                    else if (now.every((n, i) => there(n, i) || ends(n, i)) && !aimed()) short = String(now);
                    if (!placed && String(now) === short) now[0] = now[1] = 0;
                  }
                  // Moved by the page itself since: its place, not ours.
                  if (placed ? (now[0] !== placed[0] || now[1] !== placed[1]) && (now[0] || now[1])
                             : (now[0] || now[1])) return stop();
                  // To the pixel: a place at the very foot was rounded.
                  if (far[0] + 1 < Math.abs(top) || far[1] + 1 < Math.abs(left)) return;
                  if (whole) scrollTo({ top, left, behavior: 'instant' });
                  else { el.scrollTop = top; el.scrollLeft = left; }
                  placed = [el.scrollTop, el.scrollLeft];
                  // There, and stays there a moment: an app that lays out again may move it back to the top.
                  if (near(placed[0], top) && near(placed[1], left) && !look.at) look.at = Date.now();
                  if (look.at && Date.now() - look.at > 1500) stop();
                };
                timer = setInterval(look, 100);
                addEventListener('DOMContentLoaded', look);
              } catch (e) {}
            })();
            """
    }

    /// The woken page committed (Tab.didCommit): its copy goes, and the
    /// answer says the tab should arm again without it.
    static func committed(_ tab: Tab) -> Bool {
        guard tab.sleepingPlace != nil, let url = tab.built?.url, url.absoluteString != "about:blank" else { return false }
        tab.sleepingPlace = nil
        return true
    }
}
