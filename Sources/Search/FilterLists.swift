import CryptoKit
import WebKit

// EasyList and EasyPrivacy, for Shield: the two files that come with Lun
// (FilterLists/), or newer ones (FilterListNews.swift), read into WebKit's
// rules (FilterRules.swift) and compiled by WebKit, which keeps the compiled
// form on disk and enforces it itself.
//
// Compiling takes some seconds of one core and a couple of hundred megabytes,
// for a hundred and forty thousand rules. So it is done once for each version
// of the lists, when the Mac has a quiet moment, and never at launch: a launch
// asks WebKit for what is already compiled, which takes a millisecond or two,
// and until there is any, Shield's own short list is at work. After an update
// of Lun the lists compiled before it stay at work until the new ones are ready.
//
// They are kept in a folder of Lun's own rather than among WebKit's, where
// extensions keep theirs: 56 MB that can be made again don't belong in a
// backup, and what is left of an older version is Lun's to remove.
@MainActor
final class FilterLists {
    static let shared = FilterLists(files: bundled, folder: Store.file("Filter Lists"), news: true)

    /// In the app, where build.sh puts them. None in a unit test, which names
    /// files of its own.
    private static let bundled: [URL] = ["easylist.txt", "easyprivacy.txt"].compactMap {
        Bundle.main.resourceURL?.appendingPathComponent("FilterLists/\($0)")
    }

    private static let prefix = "office-shield-lists-"
    /// How often one version is begun before Lun leaves it alone. A launch
    /// that ended in the middle, quit or crashed, counts as one, so a list
    /// that brings WebKit down does so three times and no more.
    private static let goes = 3

    /// What is known between launches, in the folder beside the lists.
    struct State: Codable, Equatable {
        /// The version that is compiled, and its parts by name.
        var key: String?
        var names: [String] = []
        /// The version to compile next, how often it was begun, and since when
        /// it is wanted.
        var next: String?
        var begun = 0
        var since: Date?
        /// The macOS all this is about.
        var system: String?
    }

    private var files: [URL]
    private let folder: URL
    /// Newer files, for the ones that come with Lun.
    let news: FilterListNews?
    /// Whether Shield is on, as it was last said.
    private var on = false
    private let system: String
    private let store: WKContentRuleListStore?
    private(set) var state: State
    /// Lun's own rules, which go in with the lists' (Shield.own).
    private var own = FilterRules.Own()
    /// What these files, read this way, with Lun's own rules, come to.
    private(set) var key: String?
    private(set) var working = false
    private var watch: Timer?
    /// Told the compiled lists when they come later than the launch.
    var ready: (([WKContentRuleList]) -> Void)?

    init(files bundled: [URL], folder: URL, news wantsNews: Bool = false,
         system: String = ProcessInfo.processInfo.operatingSystemVersionString) {
        news = wantsNews ? FilterListNews(bundled: bundled, folder: folder.appendingPathComponent("Fetched")) : nil
        let files = news?.files ?? bundled
        self.files = files
        self.folder = folder
        self.system = system
        guard !files.isEmpty, files.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else {
            store = nil
            state = State()
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var kept = folder
        try? kept.setResourceValues(values)
        store = WKContentRuleListStore(url: folder)
        state = (try? Data(contentsOf: folder.appendingPathComponent("state.json"))).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        news?.fresh = { [weak self] in self?.use($0) }
    }

    private func save() {
        try? JSONEncoder().encode(state).write(to: folder.appendingPathComponent("state.json"), options: .atomic)
    }

    // MARK: - At launch

    /// The lists as they were last compiled, whatever version they are, or
    /// none. Nothing is read but the first lines of each file.
    ///
    /// None after an update of macOS too. Its WebKit may have another form for
    /// compiled lists, and one asked for a list in the old form makes it again
    /// there and then: all of them at a launch, with nothing blocked meanwhile.
    /// So it isn't asked, the short list is at work, and they are compiled when
    /// the Mac is quiet, as a new version is.
    func find(own: FilterRules.Own, _ done: @escaping ([WKContentRuleList]) -> Void) {
        self.own = own
        key = Self.key(files: files, own: own)
        if state.system != system { state = State(system: system) }
        // Fetched ones that WebKit won't have, and none from before them to go
        // on with: the ones that came with Lun, which it is known to take.
        if state.names.isEmpty, state.next == key, state.begun >= Self.goes, let news, news.forget() {
            files = news.files
            key = Self.key(files: files, own: own)
        }
        guard let store, key != nil, !state.names.isEmpty else { return done([]) }
        var found: [String: WKContentRuleList] = [:]
        var left = state.names.count
        for name in state.names {
            store.lookUpContentRuleList(forIdentifier: name) { [weak self] list, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    found[name] = list
                    left -= 1
                    guard left == 0 else { return }
                    let lists = self.state.names.compactMap { found[$0] }
                    // Half of them would block without the other half's
                    // exceptions about what is hidden: all, or made again.
                    if lists.count != self.state.names.count {
                        self.state.key = nil
                        self.state.names = []
                        return done([])
                    }
                    done(lists)
                }
            }
        }
    }

    /// What a list says of itself in its first lines, and how long it is. Nil
    /// when the file isn't a filter list.
    nonisolated static func head(of file: URL) -> (title: String, version: String, size: UInt64)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1024), let size = try? handle.seekToEnd() else { return nil }
        let lines = String(decoding: head, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        func said(_ what: String) -> String? {
            lines.first { $0.hasPrefix("! \(what): ") }.map { String($0.dropFirst(what.count + 4)) }
        }
        guard lines.first?.hasPrefix("[Adblock") == true, let version = said("Version") else { return nil }
        return (said("Title") ?? "", version, size)
    }

    nonisolated static func version(of file: URL) -> String? { head(of: file)?.version }

    /// Each file's version and size, how they are read, and Lun's own rules.
    /// Nil when a file isn't a filter list.
    static func key(files: [URL], own: FilterRules.Own) -> String? {
        var hash = SHA256()
        hash.update(data: Data("\(FilterRules.version)".utf8))
        for file in files {
            guard let (_, version, size) = head(of: file) else { return nil }
            hash.update(data: Data("\n! Version: \(version) \(size)".utf8))
        }
        for rules in [own.first, own.last] {
            guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
            hash.update(data: data)
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - A quiet moment

    /// When to compile. Nobody should notice it: not while someone types or
    /// scrolls, not on a battery being saved, not on a hot Mac. But a Mac that
    /// is never left alone gets it too, after an hour in the next pause, and
    /// after a day whatever its power.
    struct Moment {
        /// Seconds since a key, a click or a movement.
        var quiet: TimeInterval
        var locked = false
        var saving = false
        var hot = false
        /// Since this version was first wanted.
        var waited: TimeInterval

        var isGood: Bool {
            if waited > 24 * 3600 { return locked || quiet >= 2 }
            guard !saving, !hot else { return false }
            return locked || quiet >= (waited > 3600 ? 2 : 30)
        }

        @MainActor static func now(since: Date) -> Moment {
            let process = ProcessInfo.processInfo
            return Moment(quiet: ExtensionWatch.quietSeconds, locked: ExtensionWatch.screenLocked, saving: process.isLowPowerModeEnabled,
                          hot: process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
                          waited: max(0, -since.timeIntervalSinceNow))
        }
    }

    /// A probe times and counts other things, and says itself when the lists
    /// are to be there (Bench's `filterlists`); one that is there to be
    /// measured does as the shipped browser does.
    private static var onWord: Bool { getenv("SEARCH_PROBE") != nil && !Store.measuring }

    /// Whether there is a version to compile, and it hasn't failed.
    var isWanted: Bool {
        guard store != nil, let key, key != state.key else { return false }
        return state.next != key || state.begun < Self.goes
    }

    /// With Shield on: this version compiled at the next good moment, if it
    /// isn't yet. With it off, nothing is waited for, and nobody is asked for
    /// a newer one.
    func want(_ on: Bool) {
        self.on = on
        news?.want(on)
        guard on, isWanted, !working, !Self.onWord else {
            watch?.invalidate()
            watch = nil
            return
        }
        guard watch == nil else { return }
        note()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Moment.now(since: self.state.since ?? Date()).isGood else { return }
                Task { await self.compile() }
            }
        }
        // Whenever the Mac is awake anyway.
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .default)
        watch = timer
    }

    /// Newer files, come while Lun was running: these from now on. What is
    /// compiled stays at work until they are.
    private func use(_ files: [URL]) {
        self.files = files
        key = Self.key(files: files, own: own)
        want(on)
    }

    private func note() {
        guard state.next != key else { return }
        state.next = key
        state.begun = 0
        state.since = Date()
        save()
    }

    // MARK: - Compiling

    /// This version compiled now, and handed to `ready`. One at a time, each
    /// part after the one before: WebKit takes its memory by the part.
    func compile() async {
        guard let store, let key, isWanted, !working else { return }
        working = true
        watch?.invalidate()
        watch = nil
        note()
        state.begun += 1
        save()
        defer {
            working = false
            // What building them took, given back (Trim.swift).
            Trim.rulesBuilt()
            // Newer files came meanwhile.
            if self.key != key { want(on) }
        }
        var done = false
        let files = files, own = own
        do {
            var parts = try await Task.detached(priority: .utility) {
                try autoreleasepool { FilterRules.convert(try files.map { try String(contentsOf: $0, encoding: .utf8) }, own: own).parts }
            }.value
            var lists: [WKContentRuleList] = []
            while !parts.isEmpty {
                let part = parts.removeFirst()
                let name = "\(Self.prefix)\(key)-\(lists.count + 1)"
                if let list = try await store.compileContentRuleList(forIdentifier: name, encodedContentRuleList: part.json) { lists.append(list) }
            }
            state = State(key: key, names: lists.map(\.identifier), system: system)
            save()
            ready?(lists)
            done = true
        } catch {
            // Shield goes on with what it has. Another launch tries again,
            // `goes` times in all: a full disk passes, a rule WebKit refuses doesn't.
            NSLog("Filter lists: %@", "\(error)")
        }
        // An older version's, and what a launch that ended in the middle, or a
        // version given up on, left behind.
        guard done || !isWanted else { return }
        for old in await store.availableIdentifiers() ?? [] where old.hasPrefix(Self.prefix) && !state.names.contains(old) {
            try? await store.removeContentRuleList(forIdentifier: old)
        }
    }
}
