import CryptoKit
import WebKit

// EasyList and EasyPrivacy, for Shield: the two files that come with Lun
// (FilterLists/), read into WebKit's rules (FilterRules.swift) and compiled by
// WebKit, which keeps the compiled form on disk and enforces it itself.
//
// Compiling takes some seconds of one core and a couple of hundred megabytes,
// for a hundred and forty thousand rules. So it is done once for each version
// of the lists, when the Mac has a quiet moment, and never at launch: a launch
// asks WebKit for what is already compiled, which takes a millisecond or two,
// and until there is any, Shield's own short list is at work. After an update
// of Lun the lists compiled before it stay at work until the new ones are ready.
//
// They are kept in a folder of Lun's own rather than among WebKit's, where
// extensions keep theirs: 40 MB that can be made again don't belong in a
// backup, and what is left of an older version is Lun's to remove.
@MainActor
final class FilterLists {
    static let shared = FilterLists(files: bundled, folder: Store.file("Filter Lists"))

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
    }

    private let files: [URL]
    private let folder: URL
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

    init(files: [URL], folder: URL) {
        self.files = files
        self.folder = folder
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
    }

    private func save() {
        try? JSONEncoder().encode(state).write(to: folder.appendingPathComponent("state.json"), options: .atomic)
    }

    // MARK: - At launch

    /// The lists as they were last compiled, whatever version they are, or
    /// none. Nothing is read but the first lines of each file.
    func find(own: FilterRules.Own, _ done: @escaping ([WKContentRuleList]) -> Void) {
        self.own = own
        key = Self.key(files: files, own: own)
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

    /// Each file's version and size, how they are read, and Lun's own rules.
    /// Nil when a file isn't a filter list.
    static func key(files: [URL], own: FilterRules.Own) -> String? {
        var hash = SHA256()
        hash.update(data: Data("\(FilterRules.version)".utf8))
        for file in files {
            guard let handle = try? FileHandle(forReadingFrom: file), let head = try? handle.read(upToCount: 1024),
                  let size = try? handle.seekToEnd() else { return nil }
            try? handle.close()
            let lines = String(decoding: head, as: UTF8.self).split(separator: "\n")
            guard lines.first?.hasPrefix("[Adblock") == true, let version = lines.first(where: { $0.hasPrefix("! Version:") }) else { return nil }
            hash.update(data: Data("\n\(version) \(size)".utf8))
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
    /// isn't yet. With it off, nothing is waited for.
    func want(_ on: Bool) {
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
                Self.giveBack(part.json, in: folder.appendingPathComponent("ContentRuleList-\(name)"))
            }
            state = State(key: key, names: lists.map(\.identifier))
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

    /// WebKit keeps the JSON it compiled in front of what came of it: 17 of 56
    /// MB. It reads it again only when an update of macOS has another form for
    /// compiled lists, and then at the launch, all of it, with nothing blocked
    /// meanwhile. So its room on the disk is given back, the rest left where
    /// it is. After such an update WebKit finds nothing it can read there, the
    /// short list is at work, and Lun compiles the lists when the Mac is quiet.
    /// Only where the JSON is found word for word; on a disk that can't leave
    /// a hole in a file, nothing happens.
    static func giveBack(_ json: String, in file: URL) {
        guard let handle = try? FileHandle(forUpdating: file) else { return }
        defer { try? handle.close() }
        let source = json.utf8, start = Data(source.prefix(256)), end = Data(source.suffix(256))
        guard let head = try? handle.read(upToCount: 1024), let at = head.range(of: start)?.lowerBound else { return }
        let last = at + source.count
        guard (try? handle.seek(toOffset: UInt64(last - end.count))) != nil, (try? handle.read(upToCount: end.count)) == end else { return }
        // Whole blocks, or the disk refuses.
        let block = 4096
        let from = (at + block - 1) / block * block, to = last / block * block
        guard to > from else { return }
        var hole = fpunchhole_t(fp_flags: 0, reserved: 0, fp_offset: off_t(from), fp_length: off_t(to - from))
        _ = fcntl(handle.fileDescriptor, F_PUNCHHOLE, &hole)
    }
}
