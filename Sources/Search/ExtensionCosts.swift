import Foundation
import os
import WebKit

// What an extension costs, and a brake for one stuck in a loop, which only
// logs for now (ExtensionLedger.acts).
//
// Everything an extension does in a page or its worker is charged to Lun:
// each connection it opens is Lun's to route, and its scripts are held in
// Lun's own memory once for every open page. React Developer Tools, its
// worker failing as it started, reconnected from every page as fast as it
// was told it had failed: 461,527 errors in 100 seconds, one of Lun's cores
// full and the browser close to unusable (#1785), and nothing said which
// extension it was, or that it was one.
//
// Counted always, as counting is all but free (ExtensionLedger). Weighed,
// which reads files and asks the kernel, only while Settings › Extensions is
// on screen (ExtensionWeight).

/// How often one extension asks Lun for something, and what Lun does about
/// one that doesn't stop. An ask is a connection opened by one of its pages
/// or by its script in a website, or a message or connection to an app
/// (`runtime.sendNativeMessage`, `connectNative`; what Lun adds to WebKit's
/// own APIs goes that way too).
///
/// One extension, from when it was loaded. Pure bookkeeping: the caller
/// supplies the time, in seconds on any clock that only goes forward, and
/// does what the answer says.
///
/// Where the numbers come from:
/// - A loop: React Developer Tools at 4,600 a second for 100 seconds (#1785).
///   Measured on an M-series Mac, 1,500 a second from each page it is in.
/// - Honest use comes in bursts, one for each page loaded or window brought
///   back: tabs × frames × the ports each opens, one to three. Fifty tabs of
///   ten frames with three ports are 1,500 asks, over in two or three
///   seconds. A password manager opens one or two ports a frame, once, and
///   then hears from its worker over them, which is no new ask.
/// - So it is the length that tells a loop from work, not the height: the
///   limit is `limit` seconds with `wild` asks in each, out of the last
///   `window`. The least that gets there is 7,500 asks spread evenly over
///   15 seconds, the page load above five times over without a breath, and
///   Lun only restarts the extension then. It is switched off only after
///   doing the same again within ten minutes of that.
/// - A loop that asks as fast as it can, waiting for nothing, never gets
///   that far. WebKit gives a process up once 50,000 of its messages wait
///   for Lun's main thread, each ask being several: a worker is there in a
///   second or two, a page's script as soon as Lun is busy for as long.
///   WebKit's log then says it ends the process, but on macOS 26.6 that one
///   runs on, holding more by the second, and nobody hears it or can tell
///   it anything: a page is dead to its tab. So a wild second is followed
///   by a look at who made it (`cutOff`).
struct ExtensionLedger {
    /// Whether Lun acts on a loop: answers it slowly, ends a process WebKit
    /// gave up, restarts it and pauses it. Off for the first release: a limit
    /// that is too tight would break a busy but honest extension, so it is
    /// only counted, and logged as it is passed. No switch in Settings. A
    /// port the other end keeps closing is held either way (ExtensionShims):
    /// that cures a known fault (#1785) and has nothing to do with the limit.
    ///
    /// Before it is turned on, on Macs with extensions in daily use:
    ///
    ///     log show --last 7d --predicate 'subsystem == "com.lunbrowser.lun" AND category == "ExtensionCosts"'
    ///
    /// Each "would" there must be an extension that really was stuck. An
    /// honest one with a "would", or with more than 2,500 asks in ten seconds
    /// (the limit takes 5,000), means the numbers below are too tight. Then
    /// Tests/extension_runaway.py, which checks whichever way this is set.
    static let acts = false
    /// This many asks make a second a wild one. A ninth of the loop reported,
    /// so a slower Mac, which can't answer as many, reaches it too.
    static let wild = 500
    /// Wild seconds, out of the last eight, before it is answered slowly.
    static let slow = 5
    /// How long it then is: ten seconds, and twice as long each time it
    /// begins again, up to five minutes. A loop that waits for each answer
    /// is held to one round a second by that, and never needs more.
    static let slowed: ClosedRange<TimeInterval> = 10...300
    /// Wild seconds, out of the last `window`, before Lun steps in.
    static let limit = 15
    static let window = 20
    /// How long after Lun restarted it another round counts as the same loop:
    /// as long as a worker must stay up to be taken for well.
    static let again: TimeInterval = ExtensionWorkerRestarts.healthy
    /// Asks in ten seconds worth a line in Lun's log: a tenth of the limit's
    /// pace, so that how close honest extensions come can be read there. One
    /// line more each time that doubles.
    static let noted = 500

    enum Step: Equatable {
        case nothing
        /// Its busiest ten seconds so far, for the log.
        case note(Int)
        /// A wild second: whether it is still heard from is worth a look in
        /// a moment.
        case look
        case restart
        case pause
    }

    /// Its worker, or background page, was started this many times.
    private(set) var starts = 0
    private(set) var asks = 0
    /// The most it asked for in ten seconds.
    private(set) var busiest = 0
    /// How often it passed the limit, and how often it would be answered
    /// slowly: for the log, and the tests.
    private(set) var passed = 0
    private(set) var slowings = 0
    /// When Lun restarted it for a loop, or would have.
    private(set) var restarted: TimeInterval?

    /// What it has written to `chrome.storage`, about, in bytes.
    private(set) var written: UInt64 = 0
    private var rounds: UInt32 = 0

    /// The second being counted, and the nine before it that had any.
    private var second = Int.min
    private var count = 0
    private var before: [(second: Int, count: Int)] = []
    private var sum = 0
    private var wilds: [Int] = []
    /// The last wild second that is over, by its asks.
    private var loudest = 0
    /// The last time it was answered slowly: for how long, and until when.
    private var held: TimeInterval = 0
    private var until = -TimeInterval.infinity
    private var next = ExtensionLedger.noted

    mutating func started() { starts += 1 }

    /// It asked for something: what to do about it, nearly always nothing.
    mutating func asked(at now: TimeInterval) -> Step {
        let this = Int(now.rounded(.down))
        if this != second { turn(to: this) }
        asks += 1
        count += 1
        busiest = max(busiest, sum + count)
        if count == Self.wild {
            wilds.append(this)
            if wilds.count >= Self.limit { return stepIn(at: now) }
            if now >= until, wilds.filter({ $0 > this - 8 }).count >= Self.slow {
                held = min(Self.slowed.upperBound, max(Self.slowed.lowerBound, held * 2))
                until = now + held
                slowings += 1
            }
            return .look
        }
        if busiest >= next {
            while next <= busiest { next *= 2 }
            return .note(busiest)
        }
        return .nothing
    }

    /// It asked so fast that WebKit gave it up, and its process is still at
    /// it: the same as the limit reached.
    mutating func cutOff(at now: TimeInterval) -> Step { stepIn(at: now) }

    private mutating func stepIn(at now: TimeInterval) -> Step {
        wilds = []
        passed += 1
        if let restarted, now - restarted < Self.again { return .pause }
        restarted = now
        return .restart
    }

    private mutating func turn(to this: Int) {
        if count > 0 { before.append((second, count)) }
        if count >= Self.wild { loudest = count }
        before.removeAll { $0.second <= this - 10 }
        sum = before.reduce(0) { $0 + $1.count }
        wilds.removeAll { $0 <= this - Self.window }
        second = this
        count = 0
    }

    /// Whether it is answered slowly now.
    func slowed(at now: TimeInterval) -> Bool { now < until }

    /// How many times SQLite has begun the journal beside an extension's
    /// `chrome.storage` (LocalStorage.db-wal) again. Every change is written
    /// there first, and once it holds a thousand pages of 4 KB it is begun
    /// again, which its header counts: so what was written is known from 32
    /// bytes, without listening to a single change. 0 with none yet, or with
    /// the database closed.
    static func rounds(of journal: URL) -> UInt32 {
        guard let handle = try? FileHandle(forReadingFrom: journal) else { return 0 }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 32), head.count == 32 else { return 0 }
        return head[12..<16].reduce(0) { $0 << 8 | UInt32($1) }
    }
    static let round: UInt64 = 4_096_000

    /// Where its journal was as the extension was loaded: counted from there.
    mutating func begins(at rounds: UInt32) { self.rounds = rounds }

    /// Where it is now. Fewer rounds than before: the database was closed
    /// meanwhile and its journal begun anew.
    mutating func wrote(upTo now: UInt32) {
        written += UInt64(now >= rounds ? now - rounds : now) * Self.round
        rounds = now
    }

    /// Asks a second lately, over the whole seconds that had any, for the
    /// line that says why.
    var pace: Int { before.isEmpty ? count : sum / before.count }
    /// The same for one that was cut off: its last wild second.
    var burst: Int { max(count, loudest) }
}

/// What an extension holds in memory, as near as Lun can tell: an estimate,
/// and said as one. Only the processes are measured. What its scripts take
/// is worked out, as it is Lun's own memory and macOS doesn't say whose.
struct ExtensionWeight: Equatable {
    /// Its scripts, held ready for every page open.
    var scripts: UInt64 = 0
    var pages = 0
    /// Its worker and its own pages: a process of its own.
    var own: UInt64 = 0
    /// The apps on this Mac it has running for it.
    var helpers: UInt64 = 0
    var helping = 0

    var total: UInt64 { scripts + own + helpers }

    /// Less than this isn't worth a word on its row: most extensions hold a
    /// hundred megabytes or so once their worker runs, as any page does.
    static let worth: UInt64 = 300 * megabyte
    static let megabyte: UInt64 = 1 << 20

    /// For its row in Settings › Extensions; nil while it is ordinary.
    var line: String? {
        total >= Self.worth ? "holds \(Self.about(total)) of memory" : nil
    }

    /// Where it goes, for the row's tooltip.
    var parts: String {
        var parts: [String] = []
        if scripts > 0 { parts.append("\(Self.about(scripts)) for its scripts in \(pages) open page\(pages == 1 ? "" : "s")") }
        if own > 0 { parts.append("\(Self.about(own)) for its own pages and background") }
        if helping > 0 { parts.append("\(Self.about(helpers)) in \(helping == 1 ? "an app" : "\(helping) apps") it runs on this Mac") }
        return parts.isEmpty ? "" : "Memory: " + parts.joined(separator: ", ") + "."
    }

    /// To the nearest hundred megabytes, or tenth of a gigabyte, in the
    /// units Activity Monitor uses: anything finer would look measured.
    static func about(_ bytes: UInt64) -> String {
        let hundreds = (bytes + 50 * megabyte) / (100 * megabyte)
        if hundreds == 0 { return "less than 100 MB" }
        if hundreds < 10 { return "about \(hundreds * 100) MB" }
        let tenths = max(10, (bytes * 10 + 512 * megabyte) / (1024 * megabyte))
        return "about \(tenths / 10)" + (tenths % 10 == 0 ? "" : ".\(tenths % 10)") + " GB"
    }

    /// What one file of a content script takes in Lun's memory for each
    /// page: WebKit keeps a copy of it to share with the page's process, in
    /// whole pages of 16 KB, a byte a character, or two for all of them if
    /// any is beyond U+00FF. Measured with a script of 2 MB: 2.3 MB a tab,
    /// 4.3 with one "…" in it, 23 with ten sites granted, and as much in
    /// tabs on other sites as on its own.
    static func held(_ file: Data) -> UInt64 {
        var characters: UInt64 = 0, wide = false
        for byte in file where byte & 0xC0 != 0x80 {
            characters += byte >= 0xF0 ? 2 : 1
            if byte >= 0xC4 { wide = true }
        }
        let page: UInt64 = 16_384
        return (characters * (wide ? 2 : 1) + page - 1) / page * page
    }
}

/// The files extensions put into one page with `scripting.executeScript`:
/// how many times each, for every frame and every load. Unlike a content
/// script's, those copies aren't shared between frames, and one of a page
/// that was loaded again isn't let go: WebKit holds them all until the
/// page's process is gone. Bitwarden's two megabytes, in ten tabs of 13
/// frames: 458 MB, and 1.8 GB once three of the tabs had been loaded again
/// ten times (macOS 26.6).
final class ExtensionCopies {
    let process: pid_t
    private(set) var counts: [String: [[String]: Int]] = [:]

    init(in process: pid_t) { self.process = process }

    func add(_ files: [String], from id: String) { counts[id, default: [:]][files, default: 0] += 1 }
}

/// The ledgers of one profile's extensions, what they weigh, and what is
/// said of it in Settings › Extensions.
@available(macOS 15.4, *)
@MainActor
final class ExtensionCosts: ObservableObject {
    private static let log = Logger(subsystem: "com.lunbrowser.lun", category: "ExtensionCosts")

    weak var owner: Extensions?
    private(set) var ledgers: [String: ExtensionLedger] = [:]
    /// By extension, for its row: empty until Settings has asked.
    @Published private(set) var weights: [String: ExtensionWeight] = [:]
    private var files: [String: Files] = [:]
    /// By page, the big files extensions put into it themselves.
    private let copies = NSMapTable<WKWebView, ExtensionCopies>.weakToStrongObjects()

    // MARK: counting

    /// It was loaded by someone: launch, the switch, Reload. Counted from
    /// nothing, as its fresh starts are; not when Lun restarts it.
    func loaded(_ id: String) {
        var ledger = ExtensionLedger()
        ledger.begins(at: rounds(of: id))
        ledgers[id] = ledger
        files[id] = nil
    }

    private func rounds(of id: String) -> UInt32 {
        // WebKit's own name for where it keeps them; nothing is read there
        // but the head of the journal.
        let selector = NSSelectorFromString("_storageDirectoryPath")
        guard let configuration = owner?.controller.configuration, configuration.responds(to: selector),
              let path = configuration.perform(selector)?.takeUnretainedValue() as? String else { return 0 }
        return ExtensionLedger.rounds(of: URL(fileURLWithPath: path, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true).appendingPathComponent("LocalStorage.db-wal"))
    }

    func started(_ id: String) { ledgers[id, default: ExtensionLedger()].started() }

    /// It put these files into a frame of a page (`scripting.executeScript`).
    func injected(_ id: String, _ files: [String], into view: WKWebView) {
        guard let process = Stuck.process(of: view) else { return }
        if copies.object(forKey: view)?.process != process { copies.setObject(ExtensionCopies(in: process), forKey: view) }
        copies.object(forKey: view)?.add(files, from: id)
    }

    /// It opened a connection, or called an app or one of Lun's own APIs.
    /// Acted on in the next turn: this is called from inside WebKit's own
    /// call about the very extension that is then unloaded.
    func asked(_ id: String, from page: WKWebView? = nil, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let page { asked(id, from: page, in: Int(now)) }
        let slowings = ledgers[id]?.slowings ?? 0
        let step = ledgers[id, default: ExtensionLedger()].asked(at: now)
        if step == .nothing { return }
        if !ExtensionLedger.acts, let ledger = ledgers[id], ledger.slowings > slowings {
            Self.log.notice("\(id, privacy: .public) would be answered slowly from now, asking Lun for something \(ledger.pace, privacy: .public) times a second; only logged")
        }
        switch step {
        case .nothing: break
        case .look: look(at: id)
        case .note(let lately):
            Self.log.notice("\(id, privacy: .public) asked Lun for something \(lately, privacy: .public) times in ten seconds, its most so far; the limit is \(ExtensionLedger.wild, privacy: .public) a second for \(ExtensionLedger.limit, privacy: .public) seconds")
        case .restart, .pause: act(step, on: id, pace: ledgers[id]?.pace ?? 0)
        }
    }

    private func act(_ step: ExtensionLedger.Step, on id: String, pace: Int) {
        guard ExtensionLedger.acts else {
            // Nothing ends the loop, so it passes the limit every fifteen
            // seconds: said the first time, the second, the fourth and so on.
            let passed = ledgers[id]?.passed ?? 0
            guard passed & (passed - 1) == 0 else { return }
            Self.log.error("\(id, privacy: .public) passed the limit, \(passed, privacy: .public) in all, asking Lun for something \(pace, privacy: .public) times a second: it would be \(step == .pause ? "paused" : "restarted", privacy: .public); only logged")
            return
        }
        if step == .pause {
            Self.log.error("\(id, privacy: .public) is in a loop again after a restart, asking Lun for something \(pace, privacy: .public) times a second: pausing it")
            DispatchQueue.main.async { [weak owner = self.owner] in owner?.pause(id, asking: pace) }
        } else {
            Self.log.error("\(id, privacy: .public) is in a loop, asking Lun for something \(pace, privacy: .public) times a second: restarting it")
            DispatchQueue.main.async { [weak owner = self.owner] in
                owner?.revive(id, because: "it was stuck in a loop, asking Lun for something \(Self.about(pace)) times a second", checkFirst: false)
            }
        }
    }

    /// What a page's script asked for in the second being counted, by
    /// extension.
    private final class PageSecond {
        var second = 0
        var asks: [String: Int] = [:]
    }
    private let seconds = NSMapTable<WKWebView, PageSecond>.weakToStrongObjects()
    /// The pages that made a second a wild one all by themselves, which only
    /// a loop does: an honest one opens a port or three in each of its
    /// frames, once.
    private(set) var loops: [String: NSHashTable<WKWebView>] = [:]

    private func asked(_ id: String, from page: WKWebView, in second: Int) {
        let counted = seconds.object(forKey: page) ?? PageSecond()
        if counted.second == 0 { seconds.setObject(counted, forKey: page) }
        if counted.second != second { (counted.second, counted.asks) = (second, [:]) }
        counted.asks[id, default: 0] += 1
        guard counted.asks[id] == ExtensionLedger.wild else { return }
        let wild = loops[id] ?? .weakObjects()
        wild.add(page)
        loops[id] = wild
    }

    /// Those whose processes are being looked at.
    private var looking: Set<String> = []

    /// After a wild second: whether WebKit gave up its worker, or a page
    /// with the loop in it (see ExtensionLedger). Told from one with much to
    /// do by all of it at once, for twenty seconds: hardly an ask any more,
    /// though it runs, and no answer to the plainest question, which it
    /// gives between any two things it does.
    private func look(at id: String) {
        guard looking.insert(id).inserted else { return }
        var known = suspects(id, with: [:])
        Task { [weak self] in
            // The page it is in has made a wild second by itself by then.
            try? await Task.sleep(for: .seconds(1))
            while let self, let asks = self.ledgers[id]?.asks {
                known = self.suspects(id, with: known)
                let used = known.keys.reduce(into: [:]) { $0[$1] = Stuck.cpu($1) }
                guard !used.isEmpty else { break }
                try? await Task.sleep(for: .seconds(Stuck.wait))
                guard let now = self.ledgers[id]?.asks, now >= asks else { break }
                // Still heard from, half as wild or more: the count has it.
                if Double(now - asks) >= Stuck.wait * Double(ExtensionLedger.wild) / 2 { continue }
                let running = used.filter { process, before in
                    guard Stuck.started(process) == known[process], let after = Stuck.cpu(process), after >= before else { return false }
                    return Double(after - before) / 1e9 >= Stuck.wait * Self.runs
                }
                guard !running.isEmpty else { break }
                // Whoever is in it is asked, as others can share it. Nobody
                // is: the worker WebKit let go of.
                let asked = self.views(of: id).filter { view in Stuck.process(of: view).map { running[$0] != nil } ?? false }
                let answering = Set(await Self.answering(asked, within: Stuck.wait).compactMap(Stuck.process(of:)))
                let gone = running.keys.filter { !answering.contains($0) && Stuck.started($0) == known[$0] }
                guard !gone.isEmpty, let step = self.ledgers[id]?.cutOff(at: ProcessInfo.processInfo.systemUptime) else { break }
                Self.log.error("\(id, privacy: .public) asked so fast that WebKit gave up \(gone.count, privacy: .public) of its processes, still running\(ExtensionLedger.acts ? ": ending them" : "; they would be ended, only logged", privacy: .public)")
                guard ExtensionLedger.acts else {
                    self.act(step, on: id, pace: self.ledgers[id]?.burst ?? 0)
                    break
                }
                // A page is then loaded again, as after any crash; WebKit,
                // which thinks it ended the process itself, has to be told.
                let dead = asked.filter { view in Stuck.process(of: view).map(gone.contains) ?? false }
                gone.forEach(Stuck.end)
                for view in dead where self.owner?.recovery.background(of: id) !== view { Web.ended(view) }
                self.act(step, on: id, pace: self.ledgers[id]?.burst ?? 0)
                break
            }
            self?.looking.remove(id)
            self?.loops[id] = nil
        }
    }

    /// The processes that could have an extension's loop in them, with when
    /// each started, as a number can go to another process. Those known
    /// already are kept: WebKit lets go of a worker it gave up, and nothing
    /// leads to its process any more.
    private func suspects(_ id: String, with known: [pid_t: UInt64]) -> [pid_t: UInt64] {
        let views = [owner?.recovery.background(of: id)].compactMap { $0 } + (loops[id]?.allObjects ?? [])
        return known.merging(views.compactMap(Stuck.process(of:)).compactMap { process in Stuck.started(process).map { (process, $0) } }) { $1 }
            .filter { Stuck.started($0.key) == $0.value }
    }

    /// Every view that could be in a process with an extension's loop.
    private func views(of id: String) -> [WKWebView] {
        let its = owner.map { [$0.recovery.background(of: id), ExtensionOffscreen.view(for: $0.scoped(id))] } ?? []
        return Web.pages.allObjects + SidePanelPages.shared.webs + (its + [ExtensionPopup.shared.view]).compactMap { $0 }
    }

    /// The share of a core that says a process runs and isn't asleep, or
    /// waiting for you to close a dialog. A loop has a whole one, but got
    /// less than half on a Mac with much else to do.
    private static let runs = 0.25

    /// Those of these that answer anything in that time.
    private static func answering(_ views: [WKWebView], within limit: TimeInterval) async -> [WKWebView] {
        guard !views.isEmpty else { return [] }
        let heard = NSHashTable<WKWebView>.weakObjects()
        views.forEach { view in view.evaluateJavaScript("1") { _, _ in heard.add(view) } }
        try? await Task.sleep(for: .seconds(limit))
        return heard.allObjects
    }

    /// The answer to one that seems to be in a loop, held back a second.
    /// What it asked for is done first and at once: held back itself, two
    /// changes to one thing could land in the wrong order.
    func holdBack(_ id: String) async {
        guard ExtensionLedger.acts, ledgers[id]?.slowed(at: ProcessInfo.processInfo.systemUptime) == true else { return }
        try? await Task.sleep(for: .seconds(1))
    }

    /// "about 3,000": one figure, and a half where it matters.
    nonisolated static func about(_ pace: Int) -> String {
        var step = 1
        while pace / step >= 20 { step *= 10 }
        let round = max(1, (pace + step / 2) / step) * step
        return "about \(round.formatted(.number.locale(Locale(identifier: "en_US"))))"
    }

    // MARK: weighing

    /// An extension's scripts for websites: for each of the manifest's
    /// entries, the sites it is for and what one copy of its files takes.
    private struct Files {
        var loaded: Date?
        var entries: [(sites: [WKWebExtension.MatchPattern], held: UInt64)]
        /// The sites it held when `perPage` was worked out.
        var granted: Set<WKWebExtension.MatchPattern>?
        var perPage: UInt64 = 0
        /// What one copy takes of those it injects itself.
        var own: [[String]: UInt64] = [:]
    }

    /// Weighs the extensions that run. Settings › Extensions asks every few
    /// seconds while it is on screen, and nothing else does.
    func weigh() async {
        guard let owner else { return }
        let open: [WKWebView] = Web.pages.allObjects.filter {
            $0.configuration.webExtensionController === owner.controller && Stuck.process(of: $0) != nil
        }
        // Its own pages first. Two extensions' pages could share a process:
        // each is then charged its part.
        var processes: [String: Set<pid_t>] = [:]
        for id in owner.contexts.keys {
            let views = [owner.recovery.background(of: id), ExtensionOffscreen.view(for: owner.scoped(id))].compactMap { $0 }
                + open.filter { $0.url?.scheme == Extensions.scheme && $0.url?.host == id }
            processes[id] = Set(views.compactMap(Stuck.process(of:)))
        }
        let sites = open.filter { $0.url?.scheme != Extensions.scheme }
        var found: [String: ExtensionWeight] = [:]
        for (id, context) in owner.contexts {
            ledgers[id, default: ExtensionLedger()].wrote(upTo: rounds(of: id))
            let perPage = await perPage(id, context, in: owner.package(id), loaded: owner.loadedAt[id])
            let put = await put(id, into: sites, from: owner.package(id))
            var weight = ExtensionWeight()
            weight.pages = sites.filter { $0.configuration.websiteDataStore.isPersistent || context.hasAccessToPrivateData }.count
            weight.scripts = perPage * UInt64(weight.pages) + put
            for process in processes[id] ?? [] {
                let sharing = processes.values.filter { $0.contains(process) }.count
                weight.own += (Heavy.footprint(process) ?? 0) / UInt64(max(1, sharing))
            }
            let helpers = ExtensionNative.helpers(of: owner.scoped(id)).compactMap(Heavy.footprint)
            weight.helpers = helpers.reduce(0, +)
            weight.helping = helpers.count
            // Said again only once it is another number: one that wavers
            // across a rounding would have its row change every few seconds.
            if let said = weights[id], max(said.total, weight.total) - min(said.total, weight.total) < 75 * ExtensionWeight.megabyte { weight = said }
            found[id] = weight
        }
        if !Task.isCancelled, found != weights { weights = found }
    }

    /// What an extension's scripts take for one page. WebKit makes a copy
    /// for every granted site pattern that meets the script's own, and one
    /// for them all when every website is granted (see Extensions.fewest);
    /// each page gets them whether they are for its site or not.
    private func perPage(_ id: String, _ context: WKWebExtensionContext, in folder: URL, loaded: Date?) async -> UInt64 {
        var known: Files
        if let kept = files[id], kept.loaded == loaded { known = kept } else {
            let entries = (context.webExtension.manifest["content_scripts"] as? [[String: Any]] ?? []).map { entry in
                (sites: (entry["matches"] as? [String] ?? []).compactMap { try? WKWebExtension.MatchPattern(string: $0) },
                 names: (entry["js"] as? [String] ?? []) + (entry["css"] as? [String] ?? []))
            }
            let held = await Self.held(entries.map(\.names), in: folder)
            known = Files(loaded: loaded, entries: zip(entries, held).map { (sites: $0.0.sites, held: $0.1) })
        }
        let granted = Set(context.grantedPermissionMatchPatterns.keys)
        if known.granted != granted {
            known.granted = granted
            let every = granted.contains { $0.matchesAllHosts || $0.matchesAllURLs }
            known.perPage = known.entries.reduce(0) { sum, entry in
                guard !every else { return sum + entry.held }
                let copies = granted.filter { pattern in
                    entry.sites.contains { $0.matches(pattern, options: [.ignorePaths, .matchBidirectionally]) }
                }.count
                return sum + entry.held * UInt64(copies)
            }
        }
        files[id] = known
        return known.perPage
    }

    /// What the files it put into these pages itself take by now.
    private func put(_ id: String, into pages: [WKWebView], from folder: URL) async -> UInt64 {
        let counts = pages.compactMap { page -> [[String]: Int]? in
            guard let made = copies.object(forKey: page), made.process == Stuck.process(of: page) else { return nil }
            return made.counts[id]
        }
        let new = Array(Set(counts.flatMap(\.keys)).filter { files[id]?.own[$0] == nil })
        for (names, held) in zip(new, await Self.held(new, in: folder)) { files[id]?.own[names] = held }
        return counts.joined().reduce(0) { $0 + (files[id]?.own[$1.key] ?? 0) * UInt64($1.value) }
    }

    /// What each list of an extension's files takes for a page, read away
    /// from the main thread: Bitwarden's are two megabytes.
    private nonisolated static func held(_ lists: [[String]], in folder: URL) async -> [UInt64] {
        await Task.detached(priority: .utility) {
            lists.map { names in
                names.compactMap { ExtensionShims.inside($0, of: folder) }
                    .compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
                    .reduce(0) { $0 + ExtensionWeight.held($1) }
            }
        }.value
    }

    /// The tooltip on its row's line.
    func more(_ id: String) -> String {
        guard let weight = weights[id] else { return "" }
        let starts = ledgers[id]?.starts ?? 0, written = ledgers[id]?.written ?? 0
        return [weight.parts,
                starts > 1 ? "Its background has started \(starts) times since the extension was loaded." : "",
                written >= 100 * ExtensionWeight.megabyte ? "It has written \(ExtensionWeight.about(written)) to its storage since then." : ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
