import CryptoKit
import Foundation
import SQLite3

/// A year of the pages visited, beside history.json.
///
/// history.json holds the 2,000 places the address field ranks at every key,
/// all of them in memory, and is written whole. It stays as it always was,
/// so an older Lun finds it as it left it. What it had no room for was gone:
/// the page read in October. Here every page is kept, one row each, in a file
/// of its own (history.sqlite; one for every history there is), read only
/// when somebody looks: the History page, Export and extensions.
///
/// What holds (LongHistoryTests):
/// - Every change to a History is handed on in the order it was made, and an
///   answer asked for after a change is with it.
/// - A change waits here until it is in the file: with a disk that is full or
///   a folder that can't be written, it is tried again, more and more slowly,
///   and what is asked for meanwhile is answered as if it had been written.
/// - Changes that go together land together, or not at all: a Lun that dies
///   half way has the file as it was.
/// - Each launch, what history.json holds is laid in again (`catchUp`): the
///   first launch with this file, the visits of an older Lun run in between,
///   and one that died too early, are all that one thing. Only a file that is
///   to the byte the one this Lun last wrote, and said to be all here, isn't.
/// - What is cleared is out of the file, its free pages and its log
///   (`sweep`).
///
/// Everything runs on a queue of the file's own; nothing waits for it but the
/// last save of a quit. No search index beside it: going through 100,000
/// pages for a word takes 20 ms, and an index (FTS5) would double the file.
final class LongHistory: @unchecked Sendable {
    /// A page as it is handed over: what History worked out when it was
    /// visited.
    struct Page: Sendable {
        let key: String
        var url: String
        var title: String
        /// Its host without www, "" with none.
        var site: String
        /// Its title and address as they are searched, lowercased.
        var findable: String
        /// A site's front page: with no title it isn't listed.
        var door: Bool
        var count: Int
        var last: Date
    }

    enum Change: Sendable {
        /// One visit more.
        case visit(Page)
        /// From another browser, counted as it was counted there.
        case take([Page])
        /// The same, still to be made into pages: a whole history of them.
        case bring([History.Place])
        /// What history.json holds, at launch, and which file that was
        /// (`mark`): one that is all in here already isn't gone through.
        case catchUp([Page], mark: String? = nil)
        /// Everything in the history.json with this mark is here.
        case holds(String)
        /// Titles that changed since their visit, by key.
        case titles([String: Page])
        case forget(Set<String>)
        case site(String)
        case between(Date, Date)
        case clear

        var forgets: Bool {
            switch self {
            case .forget, .site, .between, .clear: return true
            case .visit, .take, .bring, .catchUp, .holds, .titles: return false
            }
        }
    }

    /// How long a page is kept after its last visit, and how many are kept
    /// whatever their age: somebody who browses little keeps it all, as they
    /// always did.
    static let lasts: TimeInterval = 365 * 86_400
    static let fewest = 3_000
    static func yearAgo(_ now: Date = Date()) -> Date { now.addingTimeInterval(-lasts) }

    let file: URL
    /// Called before the pages of history.json are first laid in, and when
    /// something is forgotten: its dated copy is made, and let go of.
    private let copy: @Sendable (_ keep: Bool) -> Void
    /// The addresses of what was forgotten, once it is: for their icons.
    private let gone: @Sendable ([URL]) -> Void
    /// The file was damaged and is begun anew: history.json's places are
    /// wanted again. Set once, before anything is handed over.
    var anew: @Sendable () -> Void = {}
    private let queue: DispatchQueue

    private let lock = NSLock()
    // Under the lock.
    private var inbox: [Change] = []
    private var titles: [String: Page] = [:]
    /// The history.json last made, until the next write says it is all here.
    private var small: String?
    /// When the next look at the inbox is, as the system's uptime.
    private var wakes = Double.infinity
    private var retired = false

    // On the queue.
    private var open: Database?
    /// Empty, for answers while the file can't be opened.
    private var standIn: Database?
    /// Handed over and not in the file yet.
    private var owed: [Change] = []
    /// Set aside while something in it was to be forgotten, or had just been:
    /// gone too, once what of it reads is in the new one without that.
    private var asides: [String] = []
    private var failures = 0
    /// No try before this: after a failure.
    private var rests = 0.0
    /// Cleared in this run: what is begun after it is no first time.
    private var cleared = false
    /// Something was forgotten and the file not written anew since.
    private var unswept = false
    private var sweeps = 0
    private var closed = false

    init(file: URL, copy: @escaping @Sendable (Bool) -> Void = { _ in }, gone: @escaping @Sendable ([URL]) -> Void = { _ in }) {
        self.file = file
        self.copy = copy
        self.gone = gone
        queue = DispatchQueue(label: "search.history.long", qos: .utility)
    }

    /// The long file of the history kept in `small`.
    static func file(beside small: URL) -> URL {
        small.deletingPathExtension().appendingPathExtension("sqlite")
    }

    /// What SQLite has beside its file.
    private static let parts = ["", "-wal", "-shm", "-journal"]

    /// The file of a history not open in this run, gone. The file itself
    /// first: a log left alone is nothing, and SQLite takes it away.
    static func remove(_ file: URL) {
        for part in parts { try? FileManager.default.removeItem(atPath: file.path + part) }
    }

    // MARK: - what is handed over

    /// `change`, to be in the file within `wait` seconds: visits a moment
    /// apart go in one write. A title that changes again and again (an inbox
    /// counting its mail) waits for the next write, or for quitting.
    func hand(_ change: Change, within wait: Double = 0.3) {
        lock.lock()
        defer { lock.unlock() }
        guard !retired else { return }
        switch change {
        case .titles(let new) where wait == .infinity:
            titles.merge(new) { $1 }
            return
        case .visit(let page): if !page.title.isEmpty { titles[page.key] = nil }
        case .forget(let keys): for key in keys { titles[key] = nil }
        case .clear, .site, .between: titles = [:]
        case .take, .bring, .catchUp, .holds, .titles: break
        }
        inbox.append(change)
        let due = ProcessInfo.processInfo.systemUptime + wait
        guard due < wakes else { return }
        wakes = due
        look(after: wait)
    }

    /// What a history.json is told by.
    static func mark(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// history.json was made, with `mark`, from places that have all been
    /// handed over. Goes in with the next write, after them, in one go: a
    /// file that says it holds them does, or says nothing.
    func holds(_ mark: String) {
        lock.lock()
        defer { lock.unlock() }
        if !retired { small = mark }
    }

    private func look(after wait: Double) {
        queue.asyncAfter(deadline: .now() + wait) {
            // Come for by something else since.
            guard self.waiting() else { return }
            self.land()
        }
    }

    private func waiting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !inbox.isEmpty || !owed.isEmpty
    }

    /// Quitting: what waits, in the file before this returns.
    func flush() {
        queue.sync {
            _ = land(atOnce: true)
            sweep()
        }
    }

    /// Lets go of the file, as a Lun that ends does: for a test that looks at
    /// it, or damages it, from beside. Opened again when it is next needed.
    func close() {
        flush()
        queue.sync { open = nil }
    }

    /// Its profile or space deleted: the file gone, and nothing written again.
    func retire() {
        lock.lock()
        retired = true
        inbox = []
        titles = [:]
        lock.unlock()
        // At once, the day's copy with it, for a Lun that quits right after,
        // and once more behind whatever was on its way in.
        LongHistory.remove(file)
        copy(false)
        queue.async {
            self.closed = true
            self.open = nil
            self.owed = []
            LongHistory.remove(self.file)
            self.copy(false)
        }
    }

    // MARK: - into the file (all on the queue)

    private func gather() {
        lock.lock()
        defer { lock.unlock() }
        wakes = .infinity
        owed += inbox
        inbox = []
        if !titles.isEmpty { owed.append(.titles(titles)) }
        titles = [:]
        if let small { owed.append(.holds(small)) }
        small = nil
    }

    /// Everything handed over so far, written. False while it waits, for room
    /// or for a folder that can be written.
    @discardableResult
    private func land(atOnce: Bool = false) -> Bool {
        gather()
        // A clear needs no room, and gives some back.
        if let at = owed.lastIndex(where: { if case .clear = $0 { return true } else { return false } }) { empty(through: at) }
        guard !owed.isEmpty else { return true }
        guard atOnce || ProcessInfo.processInfo.systemUptime >= rests else { return false }
        for last in [false, true] {
            do {
                let db = try opened()
                var forgotten: [URL] = []
                let forgets = owed.contains(where: \.forgets)
                // What is forgotten isn't to be found in a copy, nor in one
                // made now of the file it is still in.
                if forgets { copy(false) }
                try db.whole {
                    for change in owed { forgotten += try apply(change, to: db, copying: !forgets) }
                    if forgets { try db.set("unswept", to: "") }
                }
                owed = []
                failures = 0
                rests = 0
                // What was cleared is still in the log until the log is put
                // into the file and cut off.
                if forgets || db.logged > 4_000_000 { try? db.run("PRAGMA wal_checkpoint(TRUNCATE)") }
                if forgets { sweep(after: 2) }
                for aside in asides { for part in LongHistory.parts { try? FileManager.default.removeItem(atPath: aside + part) } }
                asides = []
                if !forgotten.isEmpty { gone(forgotten) }
                return true
            } catch {
                // Damaged: set aside, and what of it reads goes in the new one.
                if !last, Database.damaged(error), setAside() { continue }
                missed(error)
                return false
            }
        }
        return false
    }

    /// The file written anew from the rows that are left. Rows taken out are
    /// written over (secure_delete), but where SQLite had moved one within its
    /// page, making room for another, what it was can still be read there.
    ///
    /// Shortly after, once: a line taken away and the next one a second later,
    /// each time, would have the list wait for the whole file twice. Kept in
    /// the file until it is done, so a Lun that dies before it does it next time.
    private func sweep(after wait: Double) {
        unswept = true
        sweeps += 1
        let this = sweeps
        queue.asyncAfter(deadline: .now() + wait) { if this == self.sweeps { self.sweep() } }
    }

    private func sweep() {
        guard unswept, open != nil else { return }
        do {
            // All of it or none, as any other write. It takes twice the
            // file's size in memory for as long as it lasts: a tenth of a
            // second for 100,000 pages.
            try open?.run("VACUUM")
            try open?.run("DELETE FROM about WHERE name = 'unswept'")
            unswept = false
        } catch {
            // The first to have read all of it, and it is damaged.
            if Database.damaged(error), setAside() { land(); return }
            NSLog("Lun: couldn't write %@ anew: %@", file.lastPathComponent, "\(error)")
            sweep(after: 300)
        }
        try? open?.run("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    private func missed(_ error: Error) {
        if failures == 0 { NSLog("Lun: couldn't save %@: %@", file.lastPathComponent, "\(error)") }
        failures += 1
        let wait = min(300, 5 * pow(2, Double(min(failures, 10) - 1)))
        rests = ProcessInfo.processInfo.systemUptime + wait
        look(after: wait + 0.05)
    }

    /// All history cleared: the file goes, and with it everything handed over
    /// before. Rows taken out one by one would be as gone, and take a while.
    private func empty(through at: Int) {
        owed.removeSubrange(..<at)
        copy(false)
        open = nil
        cleared = true
        unswept = false
        LongHistory.remove(file)
        // One that won't go is emptied instead, by the change itself.
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        owed.removeFirst()
        failures = 0
        rests = 0
    }

    /// True once the file is out of the way.
    private func setAside() -> Bool {
        open = nil
        let files = FileManager.default
        guard files.fileExists(atPath: file.path) else { return false }
        // The name Store.quarantine gives, which a clear looks for
        // (Backups.wipeAside).
        var stamp = Int(Date().timeIntervalSince1970)
        func aside(_ part: String) -> String {
            file.deletingPathExtension().path + ".unreadable-\(stamp).sqlite" + part
        }
        while files.fileExists(atPath: aside("")) { stamp += 1 }
        guard rename(file.path, aside("")) == 0 else { return false }
        if unswept || owed.contains(where: \.forgets) { asides.append(aside("")) }
        unswept = false
        for part in LongHistory.parts.dropFirst() { rename(file.path + part, aside(part)) }
        var saved: [String: Page] = [:]
        LongHistory.lengthen(aside(""))
        if let old = try? Database(aside("")) {
            // As far as it goes, and on again from behind what doesn't read:
            // a little way, then twice that, until something does.
            var from = 0, step = 1
            while from < 1 << 40 {
                let start = from
                do {
                    try old.run("SELECT key, url, title, site, findable, door, count, last, id FROM places WHERE id >= ? ORDER BY id", [.int(from)]) { row in
                        let page = row.page
                        from = row.int(8) + 1
                        // A row read from a damaged file is only as good as its address.
                        if let url = URL(string: page.url), History.identity(for: url) == page.key { saved[page.key] = page }
                    }
                    break
                } catch {
                    step = from > start ? 1 : step * 2
                    from += step
                }
            }
        }
        NSLog("Lun: %@ didn't read; set aside, and %d pages of it kept", file.lastPathComponent, saved.count)
        if !saved.isEmpty { owed.insert(.take(Array(saved.values)), at: 0) }
        if !owed.contains(where: { if case .catchUp = $0 { return true } else { return false } }) { anew() }
        return true
    }

    /// A file shorter than it says it is (its 29th to 32nd byte), made that
    /// long with nothing: SQLite looks at none of it otherwise.
    private static func lengthen(_ path: String) {
        guard let file = FileHandle(forReadingAtPath: path), let head = try? file.read(upToCount: 32), head.count == 32 else { return }
        let says = head.suffix(4).reduce(0) { $0 << 8 | Int($1) } * 4_096
        guard head.starts(with: Data("SQLite format 3".utf8)), says > Database.size(path), says < 4 << 30 else { return }
        truncate(path, off_t(says))
    }

    // MARK: - what each change does

    private func apply(_ change: Change, to db: Database, copying: Bool) throws -> [URL] {
        switch change {
        case .visit(let page):
            try db.run("""
            \(Self.insert) ON CONFLICT(key) DO UPDATE SET url = excluded.url,
            title = iif(excluded.title = '', title, excluded.title), findable = iif(excluded.title = '', findable, excluded.findable),
            count = min(count + excluded.count, \(History.mostVisits)), last = max(last, excluded.last)
            """, page.values)
        case .take(let pages): try take(pages, into: db)
        case .bring(let places): try take(places.compactMap(\.page), into: db)
        case .catchUp(let pages, let mark): try catchUp(pages, mark: mark, into: db, copying: copying)
        case .holds(let mark): try db.set("holds", to: mark)
        case .titles(let new):
            for (key, page) in new {
                try db.run("UPDATE places SET title = ?, findable = ? WHERE key = ?", [.text(page.title), .text(page.findable), .text(key)])
            }
        case .forget(let keys): return try keys.flatMap { try forget("key = ?", [.text($0)], from: db) }
        case .site(let site): return try forget("site = ?", [.text(site)], from: db)
        case .between(let since, let until): return try forget("last >= ? AND last < ?", [.date(since), .date(until)], from: db)
        case .clear: return try forget("1", [], from: db)
        }
        return []
    }

    private static let insert = "INSERT INTO places (key, url, title, site, findable, door, count, last) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"

    private func forget(_ which: String, _ values: [Database.Value], from db: Database) throws -> [URL] {
        var urls: [URL] = []
        try db.run("DELETE FROM places WHERE \(which) RETURNING coalesce(url, key)", values) { row in
            if let url = URL(string: row.text(0)) { urls.append(url) }
        }
        return urls
    }

    /// The larger count, not the sum: the same browser brought in again must
    /// not count every visit twice (History.take).
    private func take(_ pages: [Page], into db: Database) throws {
        for page in pages {
            try db.run("""
            \(Self.insert) ON CONFLICT(key) DO UPDATE SET
            findable = iif(title = '', excluded.findable, findable), title = iif(title = '', excluded.title, title),
            count = max(count, excluded.count), last = max(last, excluded.last)
            """, page.values)
        }
    }

    /// history.json's places: those missing put in, those visited since moved
    /// up, in one go with what makes this the first time or not. A front page
    /// there is counted and dated by every page under it (History.record);
    /// here it is only itself, so one that is in already stays as it is.
    ///
    /// Most launches find the file the last quit left, all of it in here
    /// already: 2,000 pages looked up one by one, 16 ms, for nothing.
    private func catchUp(_ pages: [Page], mark: String?, into db: Database, copying: Bool) throws {
        let begun = try db.word("begun") != nil
        if !begun {
            if copying { copy(true) }
            try db.set("begun", to: "\(Date())")
        }
        let here = try begun && mark != nil && db.word("holds") == mark
        for page in here ? [] : pages {
            try db.run(page.door ? Self.insert + " ON CONFLICT(key) DO NOTHING" : """
            \(Self.insert) ON CONFLICT(key) DO UPDATE SET url = iif(excluded.last > last, excluded.url, url),
            findable = iif(excluded.last >= last AND excluded.title <> '', excluded.findable, findable),
            title = iif(excluded.last >= last AND excluded.title <> '', excluded.title, title),
            count = max(count, excluded.count), last = max(last, excluded.last)
            WHERE excluded.last > last OR excluded.count > count OR (excluded.last = last AND excluded.title NOT IN ('', title))
            """, page.values)
        }
        if let mark, !here { try db.set("holds", to: mark) }
        try tidy(db, keeping: Set(pages.map(\.key)))
    }

    /// Pages not visited for a year go, but for the last few thousand, and
    /// any that history.json still holds.
    ///
    /// By the clock, and a clock can be wrong: years ahead, everything is
    /// older than a year. So only where the pages say the same: one visited
    /// in the year up to a week ago, and none from after now. Nobody browses
    /// for a week with a clock that far off, as no secure site opens; and
    /// after a year away, the old pages stay the first week back.
    private func tidy(_ db: Database, keeping: Set<String>, now: Date = Date()) throws {
        let year = LongHistory.yearAgo(now)
        var sane = false
        try db.run("""
        SELECT EXISTS (SELECT 1 FROM places WHERE last >= ? AND last < ?) AND NOT EXISTS (SELECT 1 FROM places WHERE last > ?)
        """, [.date(year), .date(now.addingTimeInterval(-7 * 86_400)), .date(now.addingTimeInterval(86_400))]) { sane = $0.int(0) == 1 }
        guard sane else { return }
        var old: [String] = []
        try db.run("SELECT key FROM places WHERE last < ? AND id NOT IN (SELECT id FROM places ORDER BY last DESC LIMIT \(LongHistory.fewest))",
                   [.date(year)]) { old.append($0.text(0)) }
        for key in old where !keeping.contains(key) { try db.run("DELETE FROM places WHERE key = ?", [.text(key)]) }
    }

    // MARK: - the file

    private func opened() throws -> Database {
        if let open { return open }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try Database(file.path)
        // Whole pages, always: one cut off within its last reads as if
        // nothing were wrong, but for a page or two under a broken name.
        if db.size % 4_096 != 0 { throw Database.Failure(code: SQLITE_CORRUPT, words: "cut off") }
        // Read by others while it is written, and one sync now and then
        // rather than two for every visit.
        try db.run("PRAGMA journal_mode = WAL")
        try db.run("PRAGMA synchronous = NORMAL")
        try db.run("PRAGMA journal_size_limit = 1000000")
        try LongHistory.prepare(db)
        if cleared { try db.set("begun", to: "\(Date())") }
        if try db.word("unswept") != nil { sweep(after: 2) }
        open = db
        return db
    }

    private func elsewhere() throws -> Database {
        if let standIn { return standIn }
        let db = try Database(":memory:")
        try LongHistory.prepare(db)
        standIn = db
        return db
    }

    private static func prepare(_ db: Database) throws {
        // What is taken out is written over with zeros.
        try db.run("PRAGMA secure_delete = ON")
        try db.run("PRAGMA temp_store = MEMORY")
        try db.run("PRAGMA cache_size = -512")
        var version = 0
        try db.run("PRAGMA user_version") { version = $0.int(0) }
        // Made by a newer Lun, whose rows this one can't know: left alone,
        // and answered for from history.json.
        guard version <= 1 else { throw Database.Failure(code: SQLITE_MISMATCH, words: "made by a newer Lun") }
        if version == 0 {
            try db.whole {
                try db.run("""
                CREATE TABLE IF NOT EXISTS places (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, url TEXT, title TEXT NOT NULL,
                site TEXT NOT NULL, findable TEXT NOT NULL, door INTEGER NOT NULL, count INTEGER NOT NULL, last REAL NOT NULL)
                """)
                try db.run("CREATE INDEX IF NOT EXISTS byLast ON places (last)")
                try db.run("CREATE TABLE IF NOT EXISTS about (name TEXT PRIMARY KEY, word TEXT NOT NULL) WITHOUT ROWID")
                try db.set("rule", to: rule)
                try db.run("PRAGMA user_version = 1")
            }
        }
        if try db.word("rule") != rule { try db.whole { try rekey(db) } }
    }

    /// What makes two addresses one page (History.identity), told by what it
    /// makes of a few. Kept in the file: when a newer Lun's rule makes
    /// something else of them, its keys are made again.
    static let rule = ["HTTPS://User:Word@WWW.Example.com:8080/A//b%20C/?Q=1&q=%C3%A6#Part", "http://example.com", "https://example.com/",
                       "https://example.com/a", "https://example.com/a/", "https://example.com/a?", "https://example.com/a/?b=c&d",
                       "https://example.com/index.html", "https://example.com:443/a", "https://xn--bl-xka.example/%c3%a5"]
        .compactMap(URL.init(string:)).map(History.identity(for:)).joined(separator: "\n")

    private static func rekey(_ db: Database) throws {
        var changed: [(id: Int, url: String, key: String)] = []
        try db.run("SELECT id, coalesce(url, key), key FROM places") { row in
            guard let url = URL(string: row.text(1)) else { return }
            let key = History.identity(for: url)
            if key != row.text(2) { changed.append((row.int(0), row.text(1), key)) }
        }
        for one in changed {
            // Two that are one page now: their visits together, and the
            // later's address and title.
            try db.run("""
            UPDATE places SET count = min(places.count + other.count, \(History.mostVisits)), last = max(places.last, other.last),
            url = iif(other.last > places.last, ?2, coalesce(places.url, places.key)),
            findable = iif(places.title = '' OR (other.last > places.last AND other.title <> ''), other.findable, places.findable),
            title = iif(places.title = '' OR (other.last > places.last AND other.title <> ''), other.title, places.title)
            FROM (SELECT * FROM places WHERE id = ?1) AS other WHERE places.key = ?3
            """, [.int(one.id), .text(one.url), .text(one.key)])
            if db.changed > 0 {
                try db.run("DELETE FROM places WHERE id = ?", [.int(one.id)])
            } else {
                try db.run("UPDATE places SET url = ?2, key = ?3 WHERE id = ?1", [.int(one.id), .text(one.url), .text(one.key)])
            }
        }
        try db.set("rule", to: rule)
    }

    // MARK: - what is asked

    /// `work` on the file with everything handed over so far in it, off the
    /// main thread and in the order asked. `nothing` when whoever asked has
    /// stopped waiting (its task was cancelled), without looking.
    func ask<T: Sendable>(_ nothing: T, _ work: @escaping @Sendable (LongPages) throws -> T) async -> T {
        let stale = Stale()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { told in
                queue.async(qos: .userInitiated, flags: .enforceQoS) {
                    told.resume(returning: stale.is || self.closed ? nothing : self.answer(nothing, work))
                }
            }
        } onCancel: { stale.set() }
    }

    private final class Stale: @unchecked Sendable {
        private let lock = NSLock()
        private var stale = false
        var `is`: Bool { lock.lock(); defer { lock.unlock() }; return stale }
        func set() { lock.lock(); stale = true; lock.unlock() }
    }

    private func answer<T>(_ nothing: T, _ work: (LongPages) throws -> T) -> T {
        for last in [false, true] {
            let landed = land()
            do {
                if landed { return try work(LongPages(db: opened())) }
                let db = try open ?? elsewhere()
                // What waits, put in for as long as it takes to look, and
                // taken out again: no room on the disk is needed for that.
                return try db.pretending {
                    // A folder that can't be written at all: as it is, then.
                    do { for change in owed { _ = try apply(change, to: db, copying: false) } } catch where db === open {}
                    return try work(LongPages(db: db))
                }
            } catch {
                if !last, Database.damaged(error), setAside() { continue }
                NSLog("Lun: couldn't look in %@: %@", file.lastPathComponent, "\(error)")
            }
        }
        return nothing
    }
}

/// What can be asked of the pages kept: given to `LongHistory.ask`'s work, and
/// good only in there.
struct LongPages {
    fileprivate let db: Database

    /// The rows a query holds, as SQL. An untitled front page is left out, as
    /// History.everything leaves it out.
    private static func which(_ query: HistoryQuery) -> (String, [Database.Value]) {
        var parts = ["NOT (door AND title = '')"], values: [Database.Value] = []
        for word in query.words {
            parts.append("instr(findable, ?)")
            values.append(.text(word))
        }
        if query.since > .distantPast { parts.append("last >= ?"); values.append(.date(query.since)) }
        // Not by the order of dates (the +): nearly all of them, as a rule,
        // and one by one through the index they take five times as long.
        if query.until < .distantFuture { parts.append("+last < ?"); values.append(.date(query.until)) }
        if let site = query.site { parts.append("site = ?"); values.append(.text(site)) }
        return (parts.joined(separator: " AND "), values)
    }

    /// The pages after `last`, newest first, and whether there are more. All
    /// of them with no limit.
    func pages(_ query: HistoryQuery, after last: (key: String, at: Date)? = nil, limit: Int? = nil) throws -> (pages: [LongHistory.Page], more: Bool) {
        var (which, values) = LongPages.which(query)
        if let last {
            // Several can have one time, an import's by the hundred.
            var id = 0
            try db.run("SELECT id FROM places WHERE key = ?", [.text(last.key)]) { id = $0.int(0) }
            which += " AND (last < ? OR (last = ? AND id < ?))"
            values += [.date(last.at), .date(last.at), .int(id)]
        }
        // By the index of dates only when nearly every row it comes to is one:
        // looking for a rare word that way is reading the file in no order.
        let plain = query.words.isEmpty && query.site == nil
        var found: [LongHistory.Page] = []
        try db.run("""
        SELECT key, url, title, site, findable, door, count, last FROM places WHERE \(which)
        ORDER BY \(plain ? "last DESC, id DESC" : "+last DESC, +id DESC") LIMIT \(limit.map { $0 + 1 } ?? -1)
        """, values) { found.append($0.page) }
        guard let limit, found.count > limit else { return (found, false) }
        found.removeLast()
        return (found, true)
    }

    func counts(_ queries: [HistoryQuery]) throws -> [Int] {
        guard let first = queries.first else { return [] }
        // The same words of the same site in one go through the file.
        if queries.allSatisfy({ $0.words == first.words && $0.site == first.site }) {
            var all = first
            all.since = .distantPast
            all.until = .distantFuture
            let (which, values) = LongPages.which(all)
            var counts: [Int] = []
            try db.run("SELECT \(queries.map { _ in "sum(last >= ? AND last < ?)" }.joined(separator: ", ")) FROM places WHERE \(which)",
                       queries.flatMap { [.date($0.since), .date($0.until)] } + values) { row in
                counts = queries.indices.map { row.int(Int32($0)) }
            }
            return counts
        }
        return try queries.map { query in
            let (which, values) = LongPages.which(query)
            var count = 0
            try db.run("SELECT count(*) FROM places WHERE \(which)", values) { count = $0.int(0) }
            return count
        }
    }

    func mostVisited(_ query: HistoryQuery, limit: Int) throws -> [VisitedSite] {
        let (which, values) = LongPages.which(query)
        var sites: [VisitedSite] = []
        try db.run("""
        SELECT site, sum(count) AS visits FROM places WHERE site <> '' AND \(which) GROUP BY site ORDER BY visits DESC, site LIMIT \(limit)
        """, values) { sites.append(VisitedSite(host: $0.text(0), visits: $0.int(1))) }
        return sites
    }

    func page(_ key: String) throws -> LongHistory.Page? {
        var page: LongHistory.Page?
        try db.run("SELECT key, url, title, site, findable, door, count, last FROM places WHERE key = ?", [.text(key)]) { page = $0.page }
        return page
    }
}

private extension LongHistory.Page {
    var values: [Database.Value] {
        [.text(key), url == key ? .none : .text(url), .text(title), .text(site), .text(findable), .int(door ? 1 : 0), .int(count), .date(last)]
    }
}

// MARK: - SQLite

/// One open file, used on one queue.
private final class Database {
    struct Failure: Error, CustomStringConvertible {
        let code: Int32
        let words: String
        var description: String { "\(words) (\(code))" }
    }

    enum Value {
        case text(String), int(Int), date(Date), none
    }

    struct Row {
        fileprivate let statement: OpaquePointer
        func text(_ at: Int32) -> String {
            guard let bytes = sqlite3_column_text(statement, at) else { return "" }
            return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, at))), as: UTF8.self)
        }
        func int(_ at: Int32) -> Int { Int(sqlite3_column_int64(statement, at)) }
        /// As a Date has it, so one read back is the one that was kept.
        func date(_ at: Int32) -> Date { Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, at)) }
        /// key, url, title, site, findable, door, count, last.
        var page: LongHistory.Page {
            let key = text(0)
            return LongHistory.Page(key: key, url: sqlite3_column_type(statement, 1) == SQLITE_NULL ? key : text(1), title: text(2),
                                    site: text(3), findable: text(4), door: int(5) != 0, count: int(6), last: date(7))
        }
    }

    private let handle: OpaquePointer
    private var made: [String: OpaquePointer] = [:]
    private let path: String

    init(_ path: String) throws {
        var handle: OpaquePointer?
        let code = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil)
        guard code == SQLITE_OK, let handle else {
            let words = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no memory"
            sqlite3_close(handle)
            throw Failure(code: code, words: words)
        }
        self.handle = handle
        self.path = path
        sqlite3_busy_timeout(handle, 2_000)
    }

    deinit {
        for statement in made.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    /// Only what says so of the file itself. One that couldn't be opened or
    /// read this once is as good as it was.
    static func damaged(_ error: Error) -> Bool {
        [SQLITE_CORRUPT, SQLITE_NOTADB].contains((error as? Failure)?.code)
    }

    private func failure(_ code: Int32) -> Failure { Failure(code: code & 0xFF, words: String(cString: sqlite3_errmsg(handle))) }

    func run(_ sql: String, _ values: [Value] = [], each: ((Row) throws -> Void)? = nil) throws {
        let statement: OpaquePointer
        if let kept = made[sql] {
            statement = kept
        } else {
            var new: OpaquePointer?
            let code = sqlite3_prepare_v2(handle, sql, -1, &new, nil)
            guard code == SQLITE_OK, let new else { throw failure(code) }
            // Queries are few; one with words has a shape for each number of them.
            if made.count > 60 { for old in made.values { sqlite3_finalize(old) }; made = [:] }
            made[sql] = new
            statement = new
        }
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (at, value) in values.enumerated() {
            let at = Int32(at + 1)
            switch value {
            // SQLite makes its own copy (SQLITE_TRANSIENT).
            case .text(let text): sqlite3_bind_text(statement, at, text, Int32(text.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .int(let int): sqlite3_bind_int64(statement, at, Int64(int))
            case .date(let date): sqlite3_bind_double(statement, at, date.timeIntervalSinceReferenceDate)
            case .none: sqlite3_bind_null(statement, at)
            }
        }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW { try each?(Row(statement: statement)); continue }
            guard code == SQLITE_DONE else { throw failure(code) }
            return
        }
    }

    var changed: Int { Int(sqlite3_changes(handle)) }

    /// All of `work`, or none of it.
    func whole(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            // SQLite may have taken it back itself, with no room for one.
            if sqlite3_get_autocommit(handle) == 0 { try? run("ROLLBACK") }
            throw error
        }
    }

    /// `work`, and everything it changed taken back.
    func pretending<T>(_ work: () throws -> T) throws -> T {
        // In memory only: out of room is what this is for.
        try run("PRAGMA cache_spill = OFF")
        try run("BEGIN")
        defer {
            if sqlite3_get_autocommit(handle) == 0 { try? run("ROLLBACK") }
            try? run("PRAGMA cache_spill = ON")
        }
        return try work()
    }

    /// Bytes in the file, and in the log.
    var size: Int { Database.size(path) }
    var logged: Int { Database.size(path + "-wal") }
    static func size(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int) ?? 0
    }

    func word(_ name: String) throws -> String? {
        var word: String?
        try run("SELECT word FROM about WHERE name = ?", [.text(name)]) { word = $0.text(0) }
        return word
    }

    func set(_ name: String, to word: String) throws {
        try run("INSERT OR REPLACE INTO about (name, word) VALUES (?, ?)", [.text(name), .text(word)])
    }
}
