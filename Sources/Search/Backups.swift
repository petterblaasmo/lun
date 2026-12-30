import Foundation

/// Copies of the files that hold the shape of somebody's browser (its
/// spaces, pins, folders, tabs, groups and windows), kept in Backups/ beside
/// them. Set aside when it doesn't read (Store.read), such a file was still
/// there, and the spaces, pins and tabs in it were gone all the same.
///
///   - Backups/latest/<name>: the file as it was last saved.
///   - Backups/<yyyy-MM-dd>/<name>: the file as it was before it was first
///     replaced that day; the last 14 such days are kept. A loss saved over
///     many times since still has yesterday's. Once, a history too
///     (`keepOnce`).
///   - Backups/shrunk/<stem>.<stamp>.json: the file as it was before one
///     under a quarter of its size took its place, a full row by an empty
///     one; the last 30 are kept.
///   - Backups/synced/<stem>.<stamp>.json: the spaces, pins and pin folders
///     as they were before Sync with iCloud first merged another Mac's into
///     them, and before each time it takes some away; the last 30 of each.
///   - Backups/deleted/<space>.<stamp>.json: a space deleted, whole, for File
///     › Bring Back a Space (BringBackSpace.swift). Kept a week.
///   - Backups/removed/<space>.<stamp>.json: one deleted on another Mac, and
///     so here by the sync. Kept 30 days, the last 30 of them.
///
/// They hold the addresses of tabs, so they go with what they record: when
/// history is cleared (`wipe`), when you sign out of everything
/// (`signedOut`, all but the deleted spaces), and when a profile is deleted
/// (`forget`).
/// With no history kept (Preferences.keepsHistory) none are made of a file
/// with tabs in it but the latest, which holds what is open: a tab closed
/// since would be in the day's. Those made before stay until history is
/// cleared or their days are up, as Settings says of what is kept already.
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
    var keepsHistory = true

    static var own: Backups {
        Backups(home: Store.folder, keepsHistory: Store.settings.object(forKey: "history.keep") as? Bool ?? true)
    }

    /// The days kept, each a day something was saved.
    static let days = 14
    /// How many are kept of files that shrank, and of spaces deleted on
    /// another Mac.
    static let most = 30
    /// How long a space deleted here can be brought back, and one deleted on
    /// another Mac: longer, as it may be a while until you miss it here.
    static let week: TimeInterval = 7 * 24 * 60 * 60, month: TimeInterval = 30 * 24 * 60 * 60

    /// The lists there is one of, for every profile.
    static let lists = ["spaces.json", "pins.json", "pin-folders.json", "windows.json", "profiles.json", "put-away-groups.json"]

    /// The lists Sync with iCloud merges another Mac's into, item by item.
    static let mergedLists = ["spaces.json", "pins.json", "pin-folders.json"]

    /// The files kept, by name. Not the bookmarks, which hold no tabs and
    /// aren't cleared with them, nor what is history: the archive, the
    /// downloads. A space's row is session-<its id>.json: session-cookies-…
    /// (SessionCookies.swift) is beside it, and its cookies are never copied.
    static func keeps(_ name: String) -> Bool {
        if lists.contains(name) || name == "session.json" { return true }
        guard name.hasPrefix("session-"), name.hasSuffix(".json") else { return false }
        return UUID(uuidString: String(name.dropFirst(8).dropLast(5))) != nil
    }

    /// Whether a file kept has tabs in it, not only what they are kept in.
    private static func holdsTabs(_ name: String) -> Bool {
        !["spaces.json", "pins.json", "pin-folders.json", "profiles.json"].contains(name)
    }

    /// Held while copies are made or taken away. Nothing under it waits for
    /// Disk or for Store.
    private static let lock = NSLock()

    /// What needn't be done before a save goes on: old days taken away.
    static let tidying = DispatchQueue(label: "search.backups", qos: .utility)

    var folder: URL { home.appendingPathComponent("Backups", isDirectory: true) }
    private var latest: URL { folder.appendingPathComponent("latest", isDirectory: true) }
    private var shrunk: URL { folder.appendingPathComponent("shrunk", isDirectory: true) }
    private var synced: URL { folder.appendingPathComponent("synced", isDirectory: true) }
    private var deleted: URL { folder.appendingPathComponent("deleted", isDirectory: true) }
    private var removed: URL { folder.appendingPathComponent("removed", isDirectory: true) }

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
        lock.lock()
        let waited = owing[file] != nil && exists(file)
        if waited { owing[file] = nil }
        lock.unlock()
        // A deleted space's, there at last.
        if waited { return tell() }
        keeping(file)?.wrote(file.lastPathComponent, size)
    }

    /// What the save about to happen would take: the day's first copy, and
    /// one of a file about to lose most of what it holds. True when a new
    /// day was begun.
    @discardableResult
    func before(replacing name: String, with size: Int, now: Date = Date()) -> Bool {
        let live = home.appendingPathComponent(name)
        guard keepsHistory || !Self.holdsTabs(name) else { return false }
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

    // MARK: - the history, once

    /// A history's file as it was before its long history was first made of
    /// it (LongHistory), in the day's folder and let go of with it. Not one
    /// of the files kept (`keeps`): it holds no tabs, and is copied this once.
    func keepOnce(_ name: String, now: Date = Date()) {
        guard keepsHistory else { return }
        Self.lock.lock()
        let live = home.appendingPathComponent(name)
        // A Lun that died after this did it already.
        let done = dayFolders().contains { Self.exists($0.appendingPathComponent(name)) }
        if !done, Self.size(live) ?? 0 > 0 {
            Self.copy(live, to: folder.appendingPathComponent(Self.day(now), isDirectory: true).appendingPathComponent(name))
        }
        Self.lock.unlock()
        prune(now: now)
    }

    /// Something in that history forgotten, or all of it.
    func dropDays(of name: String) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        for day in dayFolders() where Self.exists(day.appendingPathComponent(name)) { Self.remove(day.appendingPathComponent(name)) }
    }

    /// The lists as they are, before a merge (ICloudSync): true once every
    /// one there is has a copy. None is made of a file the newest copy of
    /// which is the same.
    func beforeSync(now: Date = Date()) -> Bool { copyAside(Self.mergedLists, now: now) }

    /// The same before a space goes to another profile (SpaceMove), with the
    /// profiles.
    func beforeMove(now: Date = Date()) -> Bool { copyAside(Self.mergedLists + ["profiles.json"], now: now) }

    private func copyAside(_ lists: [String], now: Date) -> Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var all = true
        for name in lists {
            let live = home.appendingPathComponent(name), stem = Self.stem(name)
            let kept = stamped(synced).filter { $0.stem == stem }.map(\.url)
            guard let size = Self.size(live), size > 0 else { continue }
            if let last = kept.first, FileManager.default.contentsEqual(atPath: last.path, andPath: live.path) { continue }
            guard Self.copy(live, to: synced.appendingPathComponent("\(stem).\(Self.stamp(now)).json")) else { all = false; continue }
            for extra in kept.dropFirst(Self.most - 1) { Self.remove(extra) }
        }
        return all
    }

    // MARK: - as one is read

    /// Every copy of a file, the newest first.
    func copies(of name: String) -> [URL] {
        let stem = Self.stem(name)
        var found = [latest.appendingPathComponent(name)]
        found += dayFolders().reversed().map { $0.appendingPathComponent(name) }
        found = found.filter { Self.exists($0) }
        found += (stamped(shrunk) + stamped(synced)).filter { $0.stem == stem }.map { $0.url }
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

    // MARK: - the spaces deleted

    /// A space that can be brought back, as the menu lists it.
    struct Kept: Identifiable, Equatable, Sendable {
        let file: URL
        let name: String
        let profile: UUID
        let at: Date
        /// Deleted on another Mac, and so here by the sync.
        let bySync: Bool
        var id: URL { file }
    }

    /// One was kept, brought back or let go of; posted on any thread.
    static let keptChanged = Notification.Name("SearchDeletedSpacesChanged")
    private static func tell() { NotificationCenter.default.post(name: keptChanged, object: nil) }

    /// The deleted spaces whose file there was no room for, by that file:
    /// whose each was, and when it went. The lock's, as the copies are.
    nonisolated(unsafe) private static var owing: [URL: (profile: UUID, at: Date)] = [:]

    /// A space about to be deleted, in a file of its own: on disk once this
    /// returns true, before anything of it is torn down. One deleted on
    /// another Mac goes here whatever this returns, so not written now it is
    /// written once there is room, as any other save (Disk).
    @discardableResult
    func keep(_ space: DeletedSpace, bySync: Bool, now: Date = Date()) -> Bool {
        guard let data = try? JSONEncoder().encode(space) else { return false }
        let into = bySync ? removed : deleted
        let file = into.appendingPathComponent("\(space.space.id.uuidString).\(Self.stamp(now)).json")
        Self.lock.lock()
        try? FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        let kept = (try? data.write(to: file, options: .atomic)) != nil
        if kept { letGo(now: now) } else if bySync { Self.owing[file] = (space.space.profileID, now) }
        Self.lock.unlock()
        if kept { Self.tell() } else if bySync { Disk.write(file) { data } }
        return kept
    }

    /// Those waiting for room that `those` are, written no more. With the
    /// lock let go of: Disk has one of its own.
    private static func disown(_ those: ((profile: UUID, at: Date)) -> Bool) {
        lock.lock()
        let going = owing.filter { those($0.value) }.map(\.key)
        for file in going { owing[file] = nil }
        lock.unlock()
        for file in going { Disk.remove(file, now: true) }
    }

    /// The spaces that can be brought back, the last deleted first. One
    /// that doesn't read, or has nothing in it, isn't among them.
    func deletedSpaces(now: Date = Date()) -> [Kept] {
        Self.lock.lock()
        let files = kept(now: now)
        Self.lock.unlock()
        return files.sorted { $0.at > $1.at }.compactMap { kept -> Kept? in
            guard let space = DeletedSpace.read(kept.url)?.space else { return nil }
            return Kept(file: kept.url, name: space.name, profile: space.profileID, at: kept.at, bySync: kept.bySync)
        }
    }

    /// Brought back: off the list.
    func drop(_ kept: Kept) {
        Self.lock.lock()
        Self.remove(kept.file)
        Self.lock.unlock()
        Self.tell()
    }

    /// Every deleted space's file, whatever its age.
    private func everyKept() -> [(url: URL, at: Date, bySync: Bool)] {
        [(deleted, false), (removed, true)].flatMap { folder, bySync in
            stamped(folder).map { (url: $0.url, at: $0.at, bySync: bySync) }
        }
    }

    /// Those still to be kept.
    private func kept(now: Date) -> [(url: URL, at: Date, bySync: Bool)] {
        let every = everyKept()
        return every.filter { !$0.bySync && $0.at > now - Self.week }
            + every.filter { $0.bySync }.prefix(Self.most).filter { $0.at > now - Self.month }
    }

    /// The others gone, and what was left half written. True when one was.
    /// The lock is held.
    @discardableResult
    private func letGo(now: Date) -> Bool {
        let staying = Set(kept(now: now).map(\.url))
        let going = [deleted, removed].flatMap { Self.list($0, hidden: true) }.filter { !staying.contains($0) }
        for url in going { Self.remove(url) }
        return !going.isEmpty
    }

    // MARK: - cleared with what they hold

    /// History cleared in a window of `profile`, from `since` on: every copy
    /// with something of that time in it, of every file kept. A copy holds
    /// all of what its file did, so none can be cut to a space or a profile.
    /// The files themselves, whose tabs are open still, are copied afresh.
    /// `deleted`: the profile's spaces deleted in that time too. Not for the
    /// history one space keeps alone: none of them is that space.
    @MainActor static func wipe(of profile: UUID, since: Date = .distantPast, deleted: Bool = true) {
        settle()
        own.wipe(since: since)
        if deleted { own.wipeDeleted(of: profile, since: since) }
        // The history set aside for not reading, this profile's alone, and
        // the downloads', whose addresses go with any profile's.
        let spaces = Spaces.read(profile: profile).map { "history-space-\($0.id.uuidString)" }
        let mine = ["history", "archive"].map { profile == Profile.personalID ? $0 : "\($0)-\(profile.uuidString)" } + spaces
        own.wipeAside(of: Set(mine + ["downloads"]), since: since)
        // Held where it is, it is history all the same, and none of it is
        // on screen to be seen left behind. Only with all of it: what is
        // older isn't to go because it can't be read.
        guard since == .distantPast else { return }
        for name in mine + ["closed-windows"] {
            let file = Store.file(name + ".json")
            if Store.held(file) || Store.held(file.standardizedFileURL) { Disk.remove(file, now: true) }
        }
    }

    /// Signed out of everything: every copy, as an address can sign in too.
    /// Not the deleted spaces: those were promised for a week, and have the
    /// addresses of their tabs as the windows still have theirs.
    @MainActor static func signedOut() {
        settle()
        own.wipe()
    }

    /// The spaces a profile deleted from `since` on.
    func wipeDeleted(of profile: UUID, since: Date = .distantPast) {
        Self.disown { $0.profile == profile && $0.at >= since }
        Self.lock.lock()
        for kept in everyKept() where kept.at >= since {
            // One that can't be looked into may be that profile's, and goes.
            if let space = DeletedSpace.read(kept.url)?.space, space.profileID != profile { continue }
            Self.remove(kept.url)
        }
        Self.lock.unlock()
        Self.tell()
    }

    /// Every copy with something from `since` on in it, whole: the last save
    /// it holds is its date. What was set aside for not reading holds the
    /// same, and so does a save cut off before its rename
    /// (.<name>.<turn>.writing), once nothing has touched it for a minute:
    /// one of this run's is written in well under that.
    func wipe(since: Date = .distantPast, now: Date = Date()) {
        Self.lock.lock()
        for copy in everything() where Self.date(copy) >= since { Self.remove(copy) }
        for url in Self.list(home, hidden: true) {
            let name = url.lastPathComponent, date = Self.date(url)
            let going = Self.aside(name).map(Self.tells) ?? (name.hasPrefix(".") && name.hasSuffix(".writing") && date < now - 60)
            if going, date >= since { Self.remove(url) }
        }
        Self.lock.unlock()
        renew()
    }

    /// What was set aside of `stems`' files, from `since` on.
    func wipeAside(of stems: Set<String>, since: Date) {
        for url in Self.list(home) {
            guard let stem = Self.aside(url.lastPathComponent), stems.contains(stem), Self.date(url) >= since else { continue }
            Self.remove(url)
        }
    }

    /// A profile deleted, with its spaces: every copy and every file set
    /// aside that is one of theirs, or a list that names one of them. A list
    /// that can't be looked into may, and goes.
    @MainActor static func forget(profile: UUID, spaces: [UUID]) {
        settle()
        // Not one that was the profile's once and has gone to another
        // (SpaceMove): the old lists still have it there.
        own.forget([profile] + spaces, but: Set(Spaces.read().map(\.id)))
    }

    func forget(_ ids: [UUID], but living: Set<UUID> = []) {
        // The profile's spaces deleted before it, by the lists that had them.
        let known = copies(of: "spaces.json").compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? JSONDecoder().decode([Space].self, from: $0) }.joined()
        let theirs = known.filter { space in !living.contains(space.id) && space.profile.map { ids.contains($0) } ?? false }.map(\.id)
        let all = Set(ids + theirs).map(\.uuidString)
        Self.disown { ids.contains($0.profile) }
        let spaces = everyKept().map(\.url)
        func names(_ url: URL) -> Bool {
            let name = url.lastPathComponent
            if all.contains(where: { name.contains($0) }) { return true }
            guard let stem = name.split(separator: ".").first.map(String.init),
                  Self.lists.contains(stem + ".json") || stem == "closed-windows" || spaces.contains(url) else { return false }
            guard let data = try? Data(contentsOf: url) else { return true }
            return all.contains { data.range(of: Data($0.utf8)) != nil }
        }
        Self.lock.lock()
        for copy in everything() + spaces where names(copy) { Self.remove(copy) }
        for url in Self.list(home) where Self.aside(url.lastPathComponent) != nil && names(url) { Self.remove(url) }
        Self.lock.unlock()
        Self.tell()
        renew()
    }

    /// The saves asked for so far, landed: one still on its way would have
    /// the file as it was before it copied for the day, after a wipe.
    private static func settle() {
        for name in Set(lists + list(Store.folder).map(\.lastPathComponent)) where keeps(name) { Disk.settle(Store.file(name)) }
    }

    /// The stem of a file set aside for not reading (Store.quarantine), nil
    /// for any other.
    private static func aside(_ name: String) -> String? {
        name.range(of: ".unreadable-").map { String(name[..<$0.lowerBound]) }
    }

    /// Whether one set aside goes with the copies: of a file that is kept, or
    /// the windows closed (ClosedWindows.swift), which is cleared as history
    /// is and has no copies, but tells of the same tabs.
    private static func tells(_ stem: String) -> Bool { keeps(stem + ".json") || stem == "closed-windows" }

    /// Every copy of a file, half made ones included.
    private func everything() -> [URL] {
        ([latest, shrunk, synced] + dayFolders()).flatMap { Self.list($0, hidden: true) }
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
            guard !Self.exists(home.appendingPathComponent(name)) else { continue }
            if keepsHistory || !Self.holdsTabs(name) {
                guard !Self.exists(to), Self.copy(copy, to: to) else { continue }
            }
            Self.remove(copy)
        }
        renew()
        prune(now: now)
    }

    /// The days past the last 14 with something saved in them, gone, and the
    /// deleted spaces whose time is up.
    func prune(now: Date = Date()) {
        for old in dayFolders().dropLast(Self.days) { Self.remove(old) }
        Self.lock.lock()
        let fewer = letGo(now: now)
        Self.lock.unlock()
        if fewer { Self.tell() }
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

    private static func list(_ folder: URL, hidden: Bool = false) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { hidden || !$0.hasPrefix(".") }.map { folder.appendingPathComponent($0) }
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
