import Foundation

// What Lun writes about a page that is slow (SlowPage.swift measures it).
//
// "It's slow" is closed again and again for want of the same few things:
// which site, what its process was doing, what else was in there with it,
// and whether the page is any quicker without Lun round it. All of them are
// here, in words a person can read before they send them, and nothing else
// is: the site by its name alone, never the page's address, what it is
// called or who is reading it.

struct SlowReport: Equatable {
    /// What a process used while the page was watched.
    struct Use: Equatable {
        /// Of one processor core: 2 is two of them kept busy.
        var cpu: Double?
        var memory: UInt64?
        /// More, or less, than when it began.
        var grown: Int64 = 0
    }

    enum Frames: Equatable {
        /// Drawn over `time` seconds; the longest wait between two, and how
        /// many were longer than a twentieth of a second, which is seen.
        /// `slowest`: the longest a click or a key waited for its answer,
        /// where this WebKit says.
        case counted(Int, time: TimeInterval, longest: TimeInterval, stops: Int, slowest: TimeInterval?)
        case outOfSight
        /// Not a word from the page in all that time.
        case silent
        /// The page was loaded again while it was counted.
        case left
    }

    /// From when the page was asked for, in seconds, as WebKit tells it.
    struct Load: Equatable {
        var first: TimeInterval?
        var ready: TimeInterval?
        var done: TimeInterval?
    }

    /// The same address in a page with nothing of Lun's in it (PlainPage).
    enum Plain: Equatable {
        /// `elsewhere`: it was sent on to another page. `cpu`: what it went on
        /// using once it had loaded.
        case loaded(Load, elsewhere: Bool, cpu: Double?, memory: UInt64?)
        case late
        case failed
        /// The tab's page may be the answer to a form, and asking for it again
        /// could send that again.
        case form
    }

    enum Blocker: String {
        case on, off, offHere = "off for this site", broken = "on, but its list didn't load"
    }

    var version: String
    var build: Int
    var system: String
    var chip: String
    var lowPower = false
    var heat = ProcessInfo.ThermalState.nominal

    /// The site's name, as it may be told (`SlowReport.site`).
    var site: String
    var blocker = Blocker.on
    /// Those let onto this site; nil on a macOS that has none.
    var extensions: [String]?
    /// Other tabs whose pages are in the same process.
    var sharing = 0

    var seconds = 10
    var page = Use()
    var lun = Use()
    var graphics: Use?
    var network: Use?
    var frames = Frames.silent
    /// Frames a second: what a page gets here, and what the screen can do.
    var most = 60
    var screen = 60

    var load: Load?
    var plain = Plain.failed
    var pageSample: Sampled?
    var lunSample: Sampled?

    // MARK: - the site

    static let privately = "a private tab"

    /// The one thing said of where the page is. Nothing of a private tab's,
    /// and not the name of a machine on somebody's own network, which is
    /// often a person's.
    @MainActor static func site(_ url: URL?, private hidden: Bool, names: [String] = []) -> String {
        if hidden { return privately }
        guard let host = DevMode.host(of: url)?.lowercased(), !host.isEmpty else { return "a page without a site" }
        if DevMode.isLocal(host) { return "a server on this Mac" }
        let last = host.split(separator: ".").last ?? ""
        if !host.contains(".") || host.contains(":") || last.allSatisfy(\.isNumber)
            || ["local", "lan", "internal", "intranet", "home", "corp", "arpa"].contains(last) {
            return "a server on a local network"
        }
        return String(Scrub.names(names, in: host).prefix(100))
    }

    // MARK: - the text

    /// How much of the long lists is said.
    struct Room: Equatable {
        var names = 40, own = 8, most = 8, path = 14, threads = 4

        /// One step less, always in this order: the names of a great many
        /// extensions, Lun's own stack, what the page's code took itself,
        /// the way down to it, and then the rest of the names. False when
        /// there is nothing left to leave out.
        mutating func less() -> Bool {
            if names > 12 { names -= 4 }
            else if own > 3 { own -= 1 }
            else if most > 3 { most -= 1 }
            else if path > 6 { path -= 1 }
            else if names > 0 { names -= 1 }
            else if own > 0 { own -= 1 }
            else if path > 0 { path -= 1 }
            else if most > 0 { most -= 1 }
            else if threads > 0 { threads -= 1 }
            else { return false }
            return true
        }
    }

    /// The report a person reads and may send, as much of it as goes whole
    /// (Report.fits).
    func report() -> Report {
        var room = Room()
        var report = report(room)
        while !report.fits, room.less() { report = self.report(room) }
        return report
    }

    private var hidden: Bool { site == Self.privately }

    func report(_ room: Room) -> Report {
        Report(title: "Slow Page Report",
               line: "This is all of it, and nothing has been sent. It "
                   + (hidden ? "leaves out which site it was" : "names the site, but not the page")
                   + ", and leaves out your name. An issue on GitHub can be read by everyone.",
               subject: hidden ? "A slow page in Lun \(version)" : "Slow in Lun \(version): \(site)",
               ask: "What was slow, what were you doing, and is it as slow in Safari?",
               facts: facts(room))
    }

    func facts(_ room: Room = Room()) -> String {
        var lines = ["Lun \(version), build \(build)", "macOS \(system)", chip]
        if lowPower { lines.append("Low Power Mode is on") }
        switch heat {
        case .fair: lines.append("The Mac was warm")
        case .serious: lines.append("The Mac was hot, and slowed down for it")
        case .critical: lines.append("The Mac was too hot, and slowed down a lot for it")
        default: break
        }

        lines += ["", "Site: \(site)", "Ad blocker: \(blocker.rawValue)"]
        if let extensions { lines.append("Extensions let onto it: " + Self.named(extensions, most: room.names)) }
        lines.append("Other tabs in its process: \(sharing)")

        lines += ["", "In \(seconds) seconds (100% is one processor core kept busy)"]
        for (name, use) in [("The page", page), ("Lun", lun), ("Graphics, all tabs", graphics), ("Network, all tabs", network)] {
            if let said = use.flatMap(Self.said) { lines.append("\(name): \(said)") }
        }
        lines += drawn

        lines += ["", "Loading, in seconds"]
        lines.append("This tab: " + (load.map(Self.said) ?? "not told") + " (perhaps from the cache, perhaps signed in)")
        switch plain {
        case let .loaded(load, elsewhere, cpu, memory):
            lines.append("A plain page: " + Self.said(load) + " (no cache, signed out, no blocker, no extensions)")
            if let after = Self.said(Use(cpu: cpu, memory: memory)) { lines.append("The plain page once loaded: \(after)") }
            if elsewhere { lines.append("The plain page was sent on to another page, such as one to sign in, so the two may not compare") }
        case .late: lines.append("A plain page: not loaded after \(Int(PlainPage.limit)) seconds")
        case .failed: lines.append("A plain page: it couldn't be opened")
        case .form: lines.append("A plain page: not opened, as this page may be the answer to a form")
        }

        lines.append("")
        if let pageSample {
            lines += Self.said(pageSample, of: "The page", path: room.path, most: room.most, threads: room.threads)
        } else {
            lines.append("macOS gave no sample of the page")
        }
        if let lunSample {
            lines.append("")
            lines += Self.said(lunSample, of: "Lun", path: room.own, most: min(room.own, 4), threads: 0)
        }
        return lines.joined(separator: "\n")
    }

    private var drawn: [String] {
        switch frames {
        case let .counted(count, time, longest, stops, slowest):
            let rate = time > 0 ? Int((Double(count) / time).rounded()) : 0
            var lines = ["Frames: \(rate) a second of the \(most) a page gets" + (screen > most ? " (the screen can do \(screen))" : ""),
                         "Longest wait between two: \(Self.milliseconds(longest)), and \(stops) over 50 ms"]
            if let slowest { lines.append("Slowest answer to a click or a key: \(Self.milliseconds(slowest))") }
            return lines
        case .outOfSight: return ["Frames: not counted, as the page was out of sight"]
        case .silent: return ["Frames: the page didn't answer in all that time"]
        case .left: return ["Frames: not counted, as the page was loaded again"]
        }
    }

    /// A process's main thread: how busy, the way down to where the time
    /// went, and what took it.
    private static func said(_ sample: Sampled, of name: String, path most: Int, most listed: Int, threads: Int) -> [String] {
        var lines = ["\(name)'s main thread: busy \(sample.percent(sample.busy))% of the time (looked at \(sample.looks) times)"]
        // Below this it was all but idle, and what little it did says nothing.
        if sample.percent(sample.busy) >= 5 {
            let way = shortened(sample.path, to: most)
            if !way.isEmpty { lines += ["Where that went, in %, each called by the one above"] + way.map { said($0, in: sample) } }
            let took = sample.most.prefix(listed).filter { sample.percent($0.count) > 0 }
            if !took.isEmpty { lines += ["Took the most time themselves, in %"] + took.map { said($0, in: sample) } }
        }
        let others = sample.others.prefix(threads).filter { sample.percent($0.count) >= 5 }
        if !others.isEmpty {
            lines.append("Other busy threads, in %: " + others.map { "\($0.name) \(sample.percent($0.count))" }.joined(separator: ", "))
        }
        return lines
    }

    private static func said(_ share: Sampled.Share, in sample: Sampled) -> String {
        share.count == 0 ? share.name : "\(sample.percent(share.count)) \(share.name)"
    }

    /// The two ends of the way down, the last more than the first: the
    /// first say what kind of work it was, the last what it did.
    static func shortened(_ path: [Sampled.Share], to most: Int) -> [Sampled.Share] {
        guard path.count > most else { return path }
        guard most > 0 else { return [] }
        let first = most / 3
        return path.prefix(first) + [.init(name: "... \(path.count - most) more", count: 0)] + path.suffix(most - first)
    }

    private static func named(_ names: [String], most: Int) -> String {
        guard !names.isEmpty else { return "none" }
        let said = names.prefix(most).map { name in
            String(name.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ").prefix(60))
        }
        guard !said.isEmpty else { return "\(names.count)" }
        return said.joined(separator: ", ") + (names.count > most ? ", and \(names.count - most) more" : "")
    }

    // MARK: - numbers

    // Written the same whatever the Mac's language does with a number: it
    // is read by whoever fixes it.

    private static func said(_ use: Use) -> String? {
        var parts: [String] = []
        if let cpu = use.cpu { parts.append("\(Int((cpu * 100).rounded()))% CPU") }
        if let memory = use.memory { parts.append("\(bytes(memory)) memory") }
        // A few megabytes come and go in any page.
        if use.memory != nil, use.grown.magnitude >= 20_000_000 {
            parts.append("\(use.grown > 0 ? "up" : "down") \(bytes(use.grown.magnitude))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func said(_ load: Load) -> String {
        func at(_ time: TimeInterval?, or none: String = "not yet") -> String { time.map { String(format: "%.2f", $0) } ?? none }
        return "first answer \(at(load.first, or: "not told")), ready \(at(load.ready)), all of it \(at(load.done))"
    }

    static func bytes(_ count: UInt64) -> String {
        let mega = Double(count) / 1_000_000
        return mega < 1000 ? "\(Int(mega.rounded())) MB" : String(format: "%.1f GB", mega / 1000)
    }

    private static func milliseconds(_ time: TimeInterval) -> String { "\(Int((time * 1000).rounded())) ms" }
}
