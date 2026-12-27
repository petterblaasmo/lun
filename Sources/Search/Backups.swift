import Foundation

/// Copies of the files that hold the shape of somebody's browser (its
/// spaces, pins, folders, tabs, groups and windows), kept in Backups/ beside
/// them. Set aside when it doesn't read (Store.read), such a file was still
/// there, and the spaces, pins and tabs in it were gone all the same.
///
///   - Backups/latest/<name>: the file as it was last saved.
///   - Backups/<yyyy-MM-dd>/<name>: the file as it was before it was first
///     replaced that day; the last 14 such days are kept. A loss saved over
///     many times since still has yesterday's.
///   - Backups/shrunk/<stem>.<stamp>.json: the file as it was before one
///     under a quarter of its size took its place, a full row by an empty
///     one; the last 30 are kept.
///
/// They hold the addresses of tabs, so they go with what they record: when
/// history is cleared (`wipe`) and when a profile is deleted (`forget`).
/// Neither sync ever reads the folder: Sync.swift writes files of its own in
/// the folder chosen, ICloudSync sends records. Time Machine keeps it, as it
/// keeps the files themselves.
///
/// A copy, not a hard link: a link is the same bytes, and spoilt with them.
/// On APFS a copy is a clone, which writes no data of its own until one of
/// the two changes: measured, it takes about as long as a small save
/// (0.6 ms) and the same for a megabyte as for 2 KB. It is made where the
/// save is, off the main thread for the rows of tabs and the pins.
///
/// No copy ever stops a save, and none is lost to one that fails: each is
/// made beside the old one and renamed into its place. A copy keeps its
/// file's date, so one holds nothing newer than the date it carries; what
/// is newest, and what a wipe takes, go by that.
struct Backups: Sendable {
    /// Where the files are: Lun's own folder, or a test's.
    let home: URL

    static var own: Backups { Backups(home: Store.folder) }

    /// The days kept, each a day something was saved.
    static let days = 14
    /// How many are kept of files that shrank.
    static let most = 30

    /// The lists there is one of, for every profile.
    static let lists = ["spaces.json", "pins.json", "pin-folders.json", "windows.json", "profiles.json", "put-away-groups.json"]

    /// The files kept, by name. Not the bookmarks, which hold no tabs and
    /// aren't cleared with them, nor what is history: the archive, the
    /// downloads. A space's row is session-<its id>.json: session-cookies-…
    /// (SessionCookies.swift) is beside it, and its cookies are never copied.
    static func keeps(_ name: String) -> Bool {
        if lists.contains(name) || name == "session.json" { return true }
        guard name.hasPrefix("session-"), name.hasSuffix(".json") else { return false }
        return UUID(uuidString: String(name.dropFirst(8).dropLast(5))) != nil
    }

    /// Held while copies are made or taken away. Nothing under it waits for
    /// Disk or for Store.
    private static let lock = NSLock()

    /// What needn't be done before a save goes on: old days taken away.
    static let tidying = DispatchQueue(label: "search.backups", qos: .utility)

    var folder: URL { home.appendingPathComponent("Backups", isDirectory: true) }
    private var latest: URL { folder.appendingPathComponent("latest", isDirectory: true) }
    private var shrunk: URL { folder.appendingPathComponent("shrunk", isDirectory: true) }

    // MARK: - as a file is saved

    /// The copies `file` is in, when it is one that is kept: only in Lun's
    /// own folder, whatever else is written under one of these names.
    private static func keeping(_ file: URL) -> Backups? {
        guard keeps(file.lastPathComponent), file.deletingLastPathComponent().path == Store.folder.path else { return nil }
        return own
    }

    /// `file` is about to be replaced by `size` bytes (Disk.write).
    static func before(replacing file: URL, with size: Int) {
        guard let own = keeping(file), own.before(replacing: file.lastPathComponent, with: size) else { return }
        tidying.async { own.prune() }
    }

    /// `file` was replaced by `size` bytes (Disk.write).
    static func wrote(_ file: URL, _ size: Int) {
        keeping(file)?.wrote(file.lastPathComponent, size)
    }

    /// What the save about to happen would take: the day's first copy, and
    /// one of a file about to lose most of what it holds. True when a new
    /// day was begun.
    @discardableResult
    func before(replacing name: String, with size: Int, now: Date = Date()) -> Bool {
        let live = home.appendingPathComponent(name)
        // Nothing there, or nothing in it: nothing to copy.
        guard let old = Self.size(live), old > 0 else { return false }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let day = folder.appendingPathComponent(Self.day(now), isDirectory: true)
        if !Self.exists(day.appendingPathComponent(name)) {
            let begun = !Self.exists(day)
            // The day's own copy is of the same file: no other is needed.
            if Self.copy(live, to: day.appendingPathComponent(name)) { return begun }
        }
        if old > 1024, size * 4 < old {
            Self.copy(live, to: shrunk.appendingPathComponent("\(Self.stem(name)).\(Self.stamp(now)).json"))
            for extra in stamped(shrunk).dropFirst(Self.most) { Self.remove(extra.url) }
        }
        return false
    }

    /// The file as it now is, for a file that stops reading to go back to
    /// first: one saved once (pins.json, as a rule, the day the pins came)
    /// would otherwise be nowhere but in itself. Not when it isn't what was
    /// just saved: that save failed, or a newer one has landed, with its own
    /// copy to come.
    func wrote(_ name: String, _ size: Int) {
        let live = home.appendingPathComponent(name)
        guard Self.size(live) == size else { return }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        Self.copy(live, to: latest.appendingPathComponent(name))
    }

    // MARK: - as one is read

    /// Every copy of a file, the newest first.
    func copies(of name: String) -> [URL] {
        let stem = Self.stem(name)
        var found = [latest.appendingPathComponent(name)]
        found += dayFolders().reversed().map { $0.appendingPathComponent(name) }
        found = found.filter { Self.exists($0) }
        found += stamped(shrunk).filter { $0.stem == stem }.map { $0.url }
        // The latest first among those of one date.
        let dated = found.enumerated().map { (at: $0.offset, url: $0.element, date: Self.date($0.element)) }
        return dated.sorted { $0.date == $1.date ? $0.at < $1.at : $0.date > $1.date }.map { $0.url }
    }

    /// The newest copy of a file that reads, with what `decode` made of it.
    func newest<T>(of name: String, _ decode: (Data) -> T?) -> (data: Data, value: T)? {
        for copy in copies(of: name) {
            guard let data = try? Data(contentsOf: copy), !data.isEmpty, let value = decode(data) else { continue }
            return (data, value)
        }
        return nil
    }

    static func newest<T>(of file: URL, _ decode: (Data) -> T?) -> (data: Data, value: T)? {
        keeping(file)?.newest(of: file.lastPathComponent, decode)
    }

    // MARK: - what is let go of

    /// At launch: the days past the last 14 gone, and a latest copy made of
    /// every file without one, so one saved for the last time before there
    /// were copies has one too.
    static func tidy() {
        tidying.async { own.tidy() }
    }

    func tidy(now: Date = Date()) {
        // The latest copy of a file that is gone, a deleted space's row as a
        // rule, goes with today's rather than at once: the file may be gone
        // for no good reason, and this be all there is of it.
        let day = folder.appendingPathComponent(Self.day(now), isDirectory: true)
        for copy in Self.list(latest) {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            let name = copy.lastPathComponent, to = day.appendingPathComponent(name)
            guard !Self.exists(home.appendingPathComponent(name)), !Self.exists(to), Self.copy(copy, to: to) else { continue }
            Self.remove(copy)
        }
        renew()
        prune()
    }

    /// The days past the last 14 with something saved in them, gone.
    func prune() {
        for old in dayFolders().dropLast(Self.days) { Self.remove(old) }
    }

    /// A latest copy of every file there is that has none. The lock is let
    /// go of between them: a save has only one to wait for.
    private func renew() {
        for live in Self.list(home) where Self.keeps(live.lastPathComponent) {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            let copy = latest.appendingPathComponent(live.lastPathComponent)
            if !Self.exists(copy), (Self.size(live) ?? 0) > 0 { Self.copy(live, to: copy) }
        }
    }

    // MARK: -

    /// The day folders, oldest first.
    private func dayFolders() -> [URL] {
        Self.list(folder).filter { url in
            let name = url.lastPathComponent
            return name.count == 10 && name.split(separator: "-").map(\.count) == [4, 2, 2] && name.allSatisfy { $0.isNumber || $0 == "-" }
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The copies named <stem>.<stamp>.json in a folder, newest first.
    private func stamped(_ folder: URL) -> [(url: URL, stem: String, at: Date)] {
        Self.list(folder).compactMap { url -> (url: URL, stem: String, at: Date)? in
            let parts = url.lastPathComponent.split(separator: ".")
            guard parts.count == 3, parts[2] == "json", let stamp = Double(parts[1]) else { return nil }
            return (url, String(parts[0]), Date(timeIntervalSince1970: stamp / 1000))
        }.sorted { $0.at > $1.at }
    }

    /// `file` in `copy`'s place, whole or not at all: made beside it, under a
    /// name the next one takes over, and renamed.
    @discardableResult
    private static func copy(_ file: URL, to copy: URL) -> Bool {
        let files = FileManager.default
        let folder = copy.deletingLastPathComponent()
        let aside = folder.appendingPathComponent(".\(copy.lastPathComponent).writing")
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? files.removeItem(at: aside)
        if (try? files.copyItem(at: file, to: aside)) != nil, rename(aside.path, copy.path) == 0 { return true }
        try? files.removeItem(at: aside)
        return false
    }

    private static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }
    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private static func list(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.map { folder.appendingPathComponent($0) }
    }

    private static func size(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    private static func date(_ url: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? .distantPast
    }

    private static func stem(_ name: String) -> String { String(name.dropLast(5)) }

    /// Milliseconds: two copies of one file in a second each keep a name.
    private static func stamp(_ date: Date) -> String { String(Int((date.timeIntervalSince1970 * 1000).rounded())) }

    /// A day folder's name: 2026-12-27.
    static func day(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
