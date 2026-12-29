import Combine
import Foundation

// The windows closed while others stayed open, past the run that closed them.
//
// They were a list in memory, for ⇧⌘T: quit, and a window closed a moment
// before by mistake was gone with its tabs. Now the list is a file of its
// own, closed-windows.json, each window as windows.json has an open one
// (WindowRecord), so one comes back the way a relaunch brings windows back.
// History › Recently Closed lists them among the tabs, with when each was
// closed, and ⇧⌘T takes them in the same order as before the quit: every tab
// it remembers was closed since the launch, so after them.
//
// Never here: a private window, a pop-up, a small window (none of them is
// remembered when it closes), nor the last window closed, which is kept as it
// is and comes back as an open one (Browsers.closing). Never on disk: a tab's
// own history, which can hold what was typed into a page
// (Session.Entry.keepsake), and a window closed with Keep history off.
//
// A window is open or closed, never both. Closing writes this file before
// windows.json lets go of the window, and opening writes windows.json before
// the line here goes, so a crash in between leaves both, which `take` settles
// for the open one. And a profile whose last window closed keeps that
// window's rows in its session files for its next one, which opens with them:
// the line here goes then (inFiles, filesTaken).

/// One window closed, as ⇧⌘T and History bring it back.
struct ClosedWindow: Codable, Identifiable {
    var record: WindowRecord
    var at: Date
    var profile: UUID
    /// Its rows are in its profile's session files too, and the profile's
    /// next window opens with them. Nil once they aren't.
    var inFiles: Bool? = nil
    /// Closed before this launch.
    var earlier = false
    /// Closed with Keep history off: for ⇧⌘T in this run, and never written.
    var brief = false

    private enum CodingKeys: String, CodingKey { case record, at, profile, inFiles }

    var id: UUID { record.id }

    /// A page in it that isn't a pin: the pins are every window's anyway
    /// (Pins.swift).
    var holds: Bool { record.rows.values.contains { $0.tabs.contains { $0.pin == nil } } }

    /// Without its tabs' own histories, which only the newest few keep.
    var lighter: ClosedWindow {
        var window = self
        window.record.rows = record.rows.mapValues { row in
            var row = row
            for index in row.tabs.indices where row.tabs[index].keepsake != nil { row.tabs[index].keepsake = nil }
            return row
        }
        return window
    }

    /// Its record as it opens again at `now`, with the profile's spaces as
    /// they are by then.
    func returning(now: Date = Date(), spaces: [Space]) -> WindowRecord {
        var record = record
        // The space it showed is gone since: another it has tabs in, or the
        // window would open in Personal, for a space nobody knows.
        if !spaces.contains(where: { $0.id == record.space }) {
            let other = spaces.first { record.rows[$0.id.uuidString]?.tabs.contains { $0.pin == nil } == true } ?? spaces.first
            if let other { record.space = other.id }
        }
        // Tabs that close themselves count from when they were last looked
        // at (Closing.swift): with the time it lay here counted too, a
        // window closed yesterday opened with half its tabs gone again.
        let away = max(0, now.timeIntervalSince(at))
        record.rows = record.rows.mapValues { row in
            var row = row
            for index in row.tabs.indices {
                row.tabs[index].touched = row.tabs[index].touched?.addingTimeInterval(away)
                row.tabs[index].letGo = row.tabs[index].letGo?.addingTimeInterval(away)
            }
            return row
        }
        return record
    }
}

@MainActor
final class ClosedWindows: ObservableObject {
    static let shared = ClosedWindows(file: "closed-windows.json")

    /// Oldest first. Empty until `load`, which nothing that only draws a
    /// menu asks for.
    @Published private(set) var list: [ClosedWindow] = [] { didSet { drawn = nil } }

    /// Kept at most, counting those with pages in them.
    nonisolated static let cap = 25
    /// The newest, as many as there were before any was written, keep their
    /// tabs' own histories; and an empty window is remembered only as one of
    /// them.
    nonisolated static let whole = 10
    /// Kept for a month, as the Archive keeps its tabs.
    nonisolated static let lasts = Archive.lasts

    private let file: URL
    private var loaded = false

    init(file name: String) { file = Store.file(name) }

    // MARK: - reading it

    /// Read off the main thread, once last time's windows are up, so the
    /// menus have it by the time one is opened.
    func warm() {
        guard !loaded else { return }
        guard FileManager.default.fileExists(atPath: file.path) else {
            loaded = true
            return
        }
        let file = file
        Task.detached(priority: .utility) { [weak self] in
            let read = ClosedWindows.read(file)
            await self?.take(read)
        }
    }

    /// Read now, if it hasn't been. `fresh`: this launch cut the session
    /// files down first (Start with a fresh window).
    func load(fresh: Bool? = nil) {
        guard !loaded else { return }
        take(ClosedWindows.read(file), fresh: fresh)
    }

    nonisolated private static func read(_ file: URL) -> [ClosedWindow] {
        Disk.settle(file)
        return Store.read(file, decode) ?? []
    }

    /// Line by line: one that doesn't read is left out, and the others stay.
    /// Nil, for the file to be set aside, when none of them does.
    nonisolated static func decode(_ data: Data) -> [ClosedWindow]? {
        struct Line: Decodable {
            let window: ClosedWindow?
            init(from decoder: Decoder) { window = try? ClosedWindow(from: decoder) }
        }
        guard let lines = try? JSONDecoder().decode([Line].self, from: data) else { return nil }
        let windows = lines.compactMap(\.window)
        return windows.isEmpty && !lines.isEmpty ? nil : windows
    }

    /// The file's windows, unless they came some other way meanwhile.
    private func take(_ read: [ClosedWindow], fresh: Bool? = nil, now: Date = Date()) {
        guard !loaded else { return }
        loaded = true
        guard !read.isEmpty else { return }
        let fresh = fresh ?? Browsers.startedFresh
        let open = Browsers.openIDs
        var kept: [ClosedWindow] = []
        for var window in read where !open.contains(window.id) {
            // Start with a fresh window cut the files down since: what it
            // had is only here now.
            if fresh { window.inFiles = nil }
            // Its tabs are its profile's window's, open already.
            if window.inFiles == true, Browsers.holdsFiles(of: window.profile) { continue }
            window.earlier = true
            // A clock set wrong once would keep it for ever.
            window.at = min(window.at, now)
            kept.append(window)
        }
        list = ClosedWindows.trimmed(kept.sorted { $0.at < $1.at }, now: now)
        let marked = { (windows: [ClosedWindow]) in windows.filter { $0.inFiles == true }.count }
        if list.count != read.count || marked(list) != marked(read) { write() }
    }

    // MARK: - changing it

    func add(_ window: ClosedWindow) {
        load()
        list = ClosedWindows.trimmed(list + [window])
        write()
    }

    /// Out of the list to be opened: the one asked for, or the newest, and
    /// after it, `merged`, those that were one window with it
    /// (OneWindow.swift), which closed right beside it. The file still has
    /// them: `write`, once they are written down as open.
    func remove(_ id: UUID?, merged: Bool) -> [ClosedWindow] {
        load()
        guard let at = id == nil ? list.indices.last : list.lastIndex(where: { $0.id == id }) else { return [] }
        let asked = list[at]
        var run = at...at
        if merged, let merge = asked.record.merge {
            while run.lowerBound > 0, list[run.lowerBound - 1].record.merge == merge { run = (run.lowerBound - 1)...run.upperBound }
            while run.upperBound + 1 < list.count, list[run.upperBound + 1].record.merge == merge { run = run.lowerBound...(run.upperBound + 1) }
        }
        let others = list[run].filter { $0.id != asked.id }
        list.removeSubrange(run)
        return [asked] + others.reversed()
    }

    /// The windows closed at `since` or after, gone with their profile's
    /// history (Browser.clearHistory), from the file at once. With `spaces`,
    /// only those spaces' rows go: a window with other spaces' tabs in it
    /// still comes back with them.
    func forget(of profile: UUID, in spaces: Set<UUID>? = nil, since: Date) {
        load()
        var changed = false
        let left = list.compactMap { window -> ClosedWindow? in
            guard window.profile == profile, window.at >= since else { return window }
            guard let spaces else { changed = true; return nil }
            let going = window.record.rows.filter { space, row in
                !row.tabs.isEmpty && UUID(uuidString: space).map(spaces.contains) == true
            }
            guard !going.isEmpty else { return window }
            changed = true
            var left = window
            // Empty, not missing: a window that takes its profile's session
            // files writes each row it has over them.
            for space in going.keys { left.record.rows[space] = Session.Shape(tabs: [], active: 0) }
            return left.holds ? left : nil
        }
        guard changed else { return }
        list = left
        write()
    }

    /// A space going to another profile (SpaceMove): its row in each closed
    /// window of its old one, as a window of the new one closed at the same
    /// moment, or back in the one it was taken out of. The old lines keep it
    /// until the space has gone (`takeOut`).
    func lend(space: UUID, of source: UUID, to target: UUID) {
        load()
        let key = space.uuidString
        var out = list
        for window in list where window.profile == source {
            guard let row = window.record.rows[key], row.tabs.contains(where: { $0.pin == nil }) else { continue }
            if let at = out.firstIndex(where: { $0.profile == target && $0.at == window.at && $0.inFiles != true && $0.record.rows[key] == nil }) {
                out[at].record.rows[key] = row
                continue
            }
            var record = WindowRecord(space: space)
            (record.frame, record.folded, record.sidebar) = (window.record.frame, window.record.folded, window.record.sidebar)
            record.rows = [key: row]
            var piece = ClosedWindow(record: record, at: window.at, profile: target)
            (piece.earlier, piece.brief) = (window.earlier, window.brief)
            out.insert(piece, at: (out.firstIndex { $0.id == window.id } ?? out.count - 1) + 1)
        }
        guard out.count != list.count || zip(out, list).contains(where: { $0.record.rows.count != $1.record.rows.count }) else { return }
        list = out
        write()
    }

    /// And out of its old profile's: a window with nothing else goes.
    func takeOut(space: UUID, of profile: UUID) {
        let key = space.uuidString
        guard list.contains(where: { $0.profile == profile && $0.record.rows[key] != nil }) else { return }
        list = list.compactMap { window in
            guard window.profile == profile, window.record.rows[key] != nil else { return window }
            var left = window
            left.record.rows[key] = nil
            return left.holds || !window.holds ? left : nil
        }
        write()
    }

    /// A window of `profile` has its session files from now on: `showing`,
    /// it opened with what they held, which was its last window closed; or
    /// it brought rows of its own, written over them, and that window's
    /// tabs are only here. Not read yet, `take` looks for itself.
    func filesTaken(of profile: UUID, showing: Bool) {
        guard loaded, list.contains(where: { $0.profile == profile && $0.inFiles == true }) else { return }
        list = list.compactMap { window in
            guard window.profile == profile, window.inFiles == true else { return window }
            guard !showing else { return nil }
            var window = window
            window.inFiles = nil
            return window
        }
        write()
    }

    /// A month at most, and no more than the cap (see `cap`, `whole`).
    nonisolated static func trimmed(_ list: [ClosedWindow], now: Date = Date()) -> [ClosedWindow] {
        let since = now.addingTimeInterval(-lasts)
        var kept: [ClosedWindow] = []
        var held = 0
        for (back, window) in list.reversed().enumerated() where window.at >= since {
            let new = back < whole
            if window.holds {
                guard held < cap else { break }
                held += 1
                kept.append(new ? window : window.lighter)
            } else if new {
                kept.append(window)
            }
        }
        return kept.reversed()
    }

    /// On the calling thread: closing and opening a window are rare, and the
    /// order with windows.json counts (see above); and cleared is cleared.
    func write() {
        guard Store.mayWrite(file) else { return }
        let kept = list.filter { $0.holds && !$0.brief }
        guard !kept.isEmpty else { return Disk.remove(file, now: true) }
        Disk.write(file, now: true) { try? JSONEncoder().encode(kept) }
    }

    // MARK: - what a window is offered

    /// The one ⇧⌘T would bring back in a window of `profile`: the newest of
    /// the profile's own, or of any profile's closed in this run, as it has
    /// been: the last window of Work closed beside one of Personal's comes
    /// back from there. After a relaunch, each profile has only its own.
    func newest(for profile: UUID, now: Date = Date()) -> ClosedWindow? {
        let since = now.addingTimeInterval(-ClosedWindows.lasts)
        return list.last { ($0.profile == profile || !$0.earlier) && $0.at >= since }
    }

    /// Whether ⇧⌘T has a window to bring back, as a menu asks: not read
    /// yet, whether there is a file to read.
    func offers(_ profile: UUID) -> Bool {
        loaded ? newest(for: profile) != nil : FileManager.default.fileExists(atPath: file.path)
    }

    /// One closed window as History › Recently Closed has it.
    struct Line: Identifiable, Equatable {
        let id: UUID
        let at: Date
        let title: String
        /// The page in front when it closed, for its icon.
        let page: URL?
    }

    /// A profile's own closed windows with pages in them, newest first.
    /// Worked out once for as long as the list and the day stay the same:
    /// the menus are drawn at every change of the window in front.
    func lines(of profile: UUID, now: Date = Date()) -> [Line] {
        let day = Calendar.current.startOfDay(for: now)
        if let drawn, drawn.day == day, let lines = drawn.lines[profile] { return lines }
        let since = now.addingTimeInterval(-ClosedWindows.lasts)
        let lines = list.reversed().filter { $0.profile == profile && $0.at >= since && $0.holds }.map { window in
            let count = window.record.rows.values.reduce(0) { $0 + $1.tabs.filter { $0.pin == nil }.count }
            let row = window.record.rows[window.record.space.uuidString] ?? window.record.rows.values.first { !$0.tabs.isEmpty }
            let front = row.flatMap { row in
                row.tabs.indices.contains(row.active) ? row.tabs[row.active] : row.tabs.first { $0.pin == nil } ?? row.tabs.first
            }
            return Line(id: window.id, at: window.at,
                        title: "Window with \(count) \(count == 1 ? "Tab" : "Tabs"), \(When.day(window.at, now: now)) \(When.clock(window.at))",
                        page: front.flatMap { URL(string: $0.url) })
        }
        var known = drawn?.day == day ? drawn?.lines ?? [:] : [:]
        known[profile] = lines
        drawn = (day, known)
        return lines
    }
    private var drawn: (day: Date, lines: [UUID: [Line]])?
}

extension Browser {
    /// One line of History › Recently Closed: a tab, or a bulk close of
    /// them, and a window.
    enum ClosedLine: Identifiable {
        case tab(Ghost)
        case window(ClosedWindows.Line)

        var id: UUID {
            switch self {
            case .tab(let ghost): ghost.id
            case .window(let window): window.id
            }
        }

        var at: Date {
            switch self {
            case .tab(let ghost): ghost.at
            case .window(let window): window.at
            }
        }
    }

    /// History › Recently Closed, newest first: the ten last closes of tabs
    /// in this window, and the ten last windows closed of its profile.
    var closedLines: [ClosedLine] {
        let tabs = recentlyClosed.prefix(10).map(ClosedLine.tab)
        let windows = ClosedWindows.shared.lines(of: profileID).prefix(10).map(ClosedLine.window)
        return (tabs + windows).sorted { $0.at > $1.at }
    }

    /// Whether ⇧⌘T has anything to bring back.
    var hasClosed: Bool { !ghosts.isEmpty || ClosedWindows.shared.offers(profileID) }
}
