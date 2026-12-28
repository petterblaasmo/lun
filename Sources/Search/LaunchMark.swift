import AppKit

// Whether the launches before this one got as far as a window. A Lun that
// dies as it opens can't be mended from inside: the extension or the page it
// dies of is loaded again each time, and the update that would help is never
// fetched. So each launch leaves a mark, taken away once its window has been
// up for a few seconds, or it quits; when two in a row have left theirs,
// this one is careful.
//
// A careful launch loads nothing by itself. No extension is started, and no
// page: every window opens on an empty tab. That is all it does. The session
// is read as it always is, and every tab, pin, group and space stands in its
// row, asleep, as all but the tab in front do at any launch. A session left
// unread instead would be an empty one the next time it is saved, which is
// within a second or two: what is there to be kept must be in the rows. And
// what tidies at a launch, tabs whose time has run out and Start with a
// fresh window, waits for the next one.

/// What launch.json holds.
struct LaunchMark: Codable, Equatable {
    /// When the last launch began.
    var began: Date?
    /// Launches in a row that began and never got to a window, this one
    /// with them until it does.
    var unfinished = 0
    /// The crash offered last (LaunchNotice), by when it was: once each.
    var offered: Date?

    /// One can be a force quit or a power cut.
    static let most = 2

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        began = try? values.decodeIfPresent(Date.self, forKey: .began)
        unfinished = (try? values.decodeIfPresent(Int.self, forKey: .unfinished)) ?? 0
        offered = try? values.decodeIfPresent(Date.self, forKey: .offered)
    }

    /// A launch begins: when the one before it did, and whether this one is
    /// to be careful.
    mutating func begin(at now: Date) -> (previous: Date?, careful: Bool) {
        let before = (began, unfinished >= Self.most)
        began = now
        unfinished += 1
        return before
    }

    /// It got to a window, or was never to have one, or quit.
    mutating func arrive() { unfinished = 0 }

    /// Crashes from before this aren't offered: before the launch before
    /// this one, or offered already. With no launch before it on record, as
    /// the first time a Lun that keeps one runs, there is nothing to go by
    /// and nothing is.
    func since(previous: Date?) -> Date? {
        previous.map { max($0, offered ?? .distantPast) }
    }
}

@MainActor
enum Launch {
    private static let file = Store.file("launch.json")
    /// How long the window is up before the launch counts as one that
    /// worked: what a launch dies of, an extension or the page in front, is
    /// loaded just after its window shows.
    private static let settles: TimeInterval = 5

    private(set) static var mark = LaunchMark()
    private(set) static var previous: Date?
    /// Whether this launch loads nothing by itself (above).
    static var careful = false

    /// A test run is started and stopped as it suits its script, and leaves
    /// no mark, but for one trying this (SEARCH_REPORTS, with Crashes.folder).
    private static var kept: Bool { !Store.testing || Crashes.folder != nil }

    /// Before anything reads the session. Written at once: a launch that
    /// dies does so before anything later would be.
    static func begin() {
        guard kept else { return }
        Disk.settle(file)
        mark = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(LaunchMark.self, from: $0) } ?? LaunchMark()
        (previous, careful) = mark.begin(at: Date())
        save(now: true)
    }

    /// AppKit has finished launching. A launch with no window to come, one
    /// started hidden or made for a small window alone, has nothing to wait
    /// for and is no death.
    static func finished() {
        guard kept else { return }
        if NSApp.isHidden || Browsers.keptAway {
            arrived()
        } else {
            Links.onceShown {
                DispatchQueue.main.asyncAfter(deadline: .now() + settles) { MainActor.assumeIsolated { arrived() } }
            }
        }
        LaunchNotice.shared.look()
    }

    /// `now`: on the way out.
    static func arrived(now: Bool = false) {
        guard kept, mark.unfinished > 0 else { return }
        mark.arrive()
        save(now: now)
    }

    static func offered(_ crash: Date) {
        guard kept else { return }
        mark.offered = max(crash, mark.offered ?? .distantPast)
        save()
    }

    private static func save(now: Bool = false) {
        Disk.write(file, now: now) { [mark] in try? JSONEncoder().encode(mark) }
    }
}

extension Browser {
    /// The tab that would have been in front, gone to: its page loads now.
    func bringBackHeld() {
        defer { heldBack = nil }
        guard let id = heldBack, let tab = tabs.first(where: { $0.id == id }) else { return }
        select(tab)
    }
}
