import Foundation
import os
import SQLite3
import XCTest
@testable import Search

/// A year of the pages visited, kept beside the 2,000 places of history.json:
/// nothing lost past the two thousandth, nothing lost when Lun dies half way
/// or an older Lun runs in between, and nothing left behind by a clear.
///
/// Also run on their own, without the app, by Tests/HistoryRegression/year.sh.
@MainActor
final class LongHistoryTests: XCTestCase {
    private let files = FileManager.default
    /// A history of its own for each test, by its files' names.
    private var stem = ""
    private var small: URL { Store.file(stem + ".json") }
    private var long: URL { LongHistory.file(beside: small) }

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        stem = "history-long-\(UUID().uuidString)"
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try open(Store.folder)
        Disk.drain()
        for file in left(stem) { try? files.removeItem(at: file) }
        try await super.tearDown()
    }

    // MARK: - what the tests are made with

    private func history() -> History { History(file: stem + ".json") }
    private func page(_ i: Int) -> URL { URL(string: "https://site\(i % 700).example/reading/\(i)")! }
    private func address(_ text: String) -> URL { URL(string: text)! }
    private func ago(_ days: Double) -> Date { Date().addingTimeInterval(-days * 86_400) }

    /// history.json as 0.6.14 writes it.
    private struct Written: Codable {
        var url: String, key: String, title: String, count: Int, last: Date
        init(_ url: String, _ title: String, count: Int = 1, last: Date) {
            (self.url, key, self.title, self.count, self.last) = (url, url, title, count, last)
        }
    }

    private func write(_ pages: [Written]) throws {
        try JSONEncoder().encode(pages).write(to: small)
    }

    /// Every file there is of a history, its copies among them.
    private func left(_ stem: String) -> [URL] {
        let all = files.enumerator(at: Store.folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter { $0.lastPathComponent.contains(stem) }
    }

    private func holding(_ word: String) throws -> [String] {
        try left(stem).filter { try Data(contentsOf: $0).range(of: Data(word.utf8)) != nil }.map(\.lastPathComponent)
    }

    /// Everything a history lists, a stretch at a time as the page asks.
    private func every(_ history: History, _ query: HistoryQuery = HistoryQuery()) async -> [History.Trace] {
        var all: [History.Trace] = []
        while true {
            let next = await history.page(query, after: all.last, limit: 700)
            all += next.traces
            if !next.more { return all }
        }
    }

    private func open(_ folder: URL) throws { try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
    private func close(_ folder: URL) throws { try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path) }

    /// `sql` on the long file, from beside the app; the first column of what
    /// it answers.
    @discardableResult
    private func sql(_ text: String) throws -> [String] {
        var db: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(long.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_prepare_v2(db, text, -1, &statement, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        var out: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW { out.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "") }
        XCTAssertEqual(sqlite3_errcode(db), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
        return out
    }

    /// The dated copies of history.json.
    private func copies() -> [URL] { left(stem).filter { $0.path.contains("/Backups/") } }

    /// A year in the two files, with nobody holding them: `pages` pages, a
    /// minute apart, up to `days` ago.
    private func written(_ pages: Int, days: Double = 100, and last: String? = nil) async throws {
        let history = history()
        await history.ready()
        for i in 0..<pages { history.record(page(i), title: "Reading \(i)", at: ago(days).addingTimeInterval(Double(i) * 60)) }
        if let last { history.record(address("https://last.example/\(last)"), title: last) }
        history.flush()
        history.long.close()
    }

    // MARK: - nothing lost

    func testPagesPastTheTwoThousandthAreStillThere() async throws {
        let first = history()
        for i in 0..<5_000 { first.record(page(i), title: "Reading \(i)", at: ago(200).addingTimeInterval(Double(i) * 60)) }
        first.flush()

        let again = history()
        let all = await every(again)
        XCTAssertEqual(all.count, 5_000, "every page, not the best 2,000")
        XCTAssertEqual(Set(all.map(\.key)).count, all.count, "each once")
        XCTAssertEqual(all.first?.title, "Reading 4999", "newest first")
        XCTAssertEqual(all.last?.title, "Reading 0")
        let found = await again.page(HistoryQuery("reading/17 site17"))
        XCTAssertTrue(found.traces.contains { $0.url == page(17) }, "found by its words")
        again.retire()
    }

    func testAnImportPastTheThreeThousandthIsStillThere() async throws {
        let history = history()
        for i in 0..<3_500 { history.take(page(i), title: "Brought \(i)", count: 2, last: ago(1 + Double(i) * 0.05)) }
        history.settle()
        let all = await every(history)
        XCTAssertEqual(all.count, 3_500)
        history.retire()
    }

    /// What 0.6.14 left is there whole at the first launch, and its file is
    /// left for it to go back to.
    func testTheFileOf0614ComesAlong() async throws {
        let pages = (0..<2_000).map { Written(page($0).absoluteString, "Old \($0)", count: 3, last: ago(Double($0) / 20)) }
        try write(pages)
        let before = try Data(contentsOf: small)

        let history = history()
        let all = await every(history)
        XCTAssertEqual(all.count, 2_000)
        XCTAssertEqual(all.first { $0.url == page(5) }?.count, 3)
        history.flush()
        XCTAssertEqual(try Data(contentsOf: small), before, "nothing visited: the file is as it was")

        // Past the 2,000 now, and the first ones are still there.
        for i in 2_000..<4_500 { history.record(page(i), title: "New \(i)") }
        history.flush()
        let again = self.history()
        let later = await every(again)
        XCTAssertEqual(later.count, 4_500)
        again.retire()
    }

    /// Gone back to 0.6.14 for a while, which knows only its own file.
    func testWhatWasVisitedIn0614InBetweenIsTakenIn() async throws {
        let first = history()
        for i in 0..<3_000 { first.record(page(i), title: "Reading \(i)", at: ago(100).addingTimeInterval(Double(i))) }
        first.flush()

        var kept = try JSONDecoder().decode([Written].self, from: Data(contentsOf: small))
        let one = try XCTUnwrap(kept.firstIndex { $0.url == page(2_990).absoluteString })
        kept[one].count = 9
        kept[one].last = ago(1)
        kept.append(Written("https://while.example/away", "While away", count: 2, last: ago(0.5)))
        try write(kept)

        let again = history()
        let all = await every(again)
        XCTAssertEqual(all.count, 3_001, "what was there, and the one page more")
        XCTAssertEqual(all.first?.title, "While away")
        let seen = try XCTUnwrap(all.first { $0.url == page(2_990) })
        XCTAssertEqual(seen.count, 9)
        XCTAssertEqual(seen.last.timeIntervalSince1970, ago(1).timeIntervalSince1970, accuracy: 5)
        again.retire()
    }

    /// The file the last quit left is all in here, and isn't gone through at
    /// the next launch; any other is. Told by a place taken out from beside:
    /// only a file gone through brings it back.
    func testOnlyAFileItHasntTakenInIsGoneThrough() async throws {
        try await written(50)
        let gone = page(20).absoluteString
        func out() throws { try sql("DELETE FROM places WHERE key = '\(gone)'") }
        func launched() async -> [String] {
            let history = history()
            let keys = await every(history).map(\.key)
            history.long.close()
            return keys
        }
        try out()
        let skipped = await launched()
        XCTAssertEqual(skipped.count, 49, "the same file: nothing to take in")

        // One byte more, as any other Lun would leave it.
        try (Data(contentsOf: small) + Data(" ".utf8)).write(to: small)
        let taken = await launched()
        XCTAssertEqual(taken.count, 50, "another file: gone through")
        XCTAssertTrue(taken.contains(gone))

        try out()
        try sql("DELETE FROM about WHERE name = 'holds'")
        let unsure = await launched()
        XCTAssertEqual(unsure.count, 50, "not said to be here: gone through")
    }

    /// Dead before its last visits were in the long file, with history.json
    /// written: what that says it holds is an older one.
    func testAFileWrittenBeforeItsVisitsWereInIsGoneThrough() async throws {
        try await written(50)
        let before = try Data(contentsOf: long)
        try await written(3, days: 10, and: "late")
        for part in ["-wal", "-shm"] { try? files.removeItem(atPath: long.path + part) }
        try before.write(to: long)
        let all = await every(history())
        XCTAssertTrue(all.contains { $0.title == "late" })
        XCTAssertEqual(all.first?.title, "late")
    }

    func testTwoHistoriesKeepApart() async throws {
        let one = history(), other = History(file: stem + "-other.json")
        for i in 0..<2_600 { one.record(page(i), title: "Mine \(i)", at: ago(10).addingTimeInterval(Double(i))) }
        other.record(address("https://work.example/plan"), title: "Theirs")
        let mine = await every(one), theirs = await every(other)
        XCTAssertEqual(mine.count, 2_600)
        XCTAssertEqual(theirs.map(\.title), ["Theirs"])
        other.forget()
        let after = await every(one)
        XCTAssertEqual(after.count, 2_600, "clearing one leaves the other")
        one.retire()
        other.retire()
    }

    // MARK: - dying half way

    /// The copy of history.json made, and then nothing more: the next launch
    /// starts over, with that one copy.
    func testDyingBetweenTheCopyAndTheFileStartsOver() async throws {
        try write((0..<900).map { Written(page($0).absoluteString, "Old \($0)", count: 2, last: ago(Double($0) / 20 + 1)) })
        let first = history()
        let before = await every(first)
        XCTAssertEqual(before.count, 900)
        XCTAssertEqual(copies().count, 1)
        first.flush()
        // As it was before the pages went in.
        try sql("DELETE FROM places")
        try sql("DELETE FROM about WHERE name = 'begun'")

        let again = history()
        let after = await every(again)
        XCTAssertEqual(after.map(\.key), before.map(\.key))
        XCTAssertEqual(after.map(\.count), before.map(\.count), "taken in again, not counted again")
        XCTAssertEqual(copies().count, 1)
        again.retire()
    }

    /// A file cut off anywhere: nothing of history.json's is missing, none
    /// is there twice, and the next launch is as any other.
    func testAFileCutOffAnywhereIsMadeWhole() async throws {
        try await written(2_600)
        let whole = try Data(contentsOf: long)
        let kept = try JSONDecoder().decode([Written].self, from: Data(contentsOf: small)).filter { !$0.title.isEmpty }
        for size in [0, 60, 4_096, 9_000, whole.count / 3, whole.count / 2, whole.count - 4_096, whole.count - 1] {
            for file in left(stem) where file.lastPathComponent != small.lastPathComponent { try files.removeItem(at: file) }
            try whole.prefix(size).write(to: long)
            for _ in 0..<2 {
                let history = history()
                let all = await every(history)
                let keys = Set(all.map(\.key))
                XCTAssertEqual(keys.count, all.count, "cut at \(size): each once")
                XCTAssertTrue(keys.isSuperset(of: kept.map(\.key)), "cut at \(size): all of history.json's")
                XCTAssertTrue(all.allSatisfy { $0.count == 1 }, "cut at \(size): none counted twice")
                if size >= whole.count / 2 { XCTAssertGreaterThan(keys.count, kept.count + 300, "cut at \(size): and what was before the cut") }
                history.flush()
            }
        }
    }

    /// Something else under its name, or its middle written over: set aside
    /// whole under the name a clear looks for, and begun anew.
    func testADamagedFileIsSetAsideAndWhatReadsIsKept() async throws {
        try await written(2_600)
        var bytes = try Data(contentsOf: long)
        let middle = bytes.count / 2
        bytes.replaceSubrange(middle..<middle + 12_288, with: Data(repeating: 0x5A, count: 12_288))
        try bytes.write(to: long)
        let history = history()
        let all = await every(history)
        XCTAssertGreaterThan(all.count, 2_450, "but for the pages written over, it reads")
        XCTAssertEqual(Set(all.map(\.key)).count, all.count)
        let aside = left(stem).filter { $0.lastPathComponent.hasPrefix(stem + ".unreadable-") && $0.pathExtension == "sqlite" }
        XCTAssertEqual(aside.count, 1)
        history.record(address("https://after.example/"), title: "After")
        history.flush()
        XCTAssertEqual(try sql("PRAGMA integrity_check"), ["ok"])

        history.retire()
    }

    func testSomethingElseUnderItsNameIsSetAside() async throws {
        try await written(2_600)
        try Data("Not a database at all, but long enough to look like one.".utf8).write(to: long)
        let history = history()
        let all = await every(history)
        XCTAssertGreaterThan(all.count, 1_200, "history.json's")
        XCTAssertEqual(left(stem).filter { $0.lastPathComponent.contains(".unreadable-") && $0.pathExtension == "sqlite" }.count, 1)
        history.retire()
    }

    /// A folder that can't be written: everything answers, nothing is held
    /// up, and it is in the file once there is somewhere to put it.
    func testAFolderThatCantBeWrittenLosesNothing() async throws {
        try await written(300)
        try close(Store.folder)
        let shut = history()
        shut.record(address("https://shut.example/one"), title: "While shut")
        let seen = await every(shut)
        XCTAssertEqual(seen.count, 301)
        XCTAssertEqual(seen.first?.title, "While shut")
        shut.record(address("https://shut.example/two"), title: "Again")
        let more = await shut.page(HistoryQuery("shut.example"))
        XCTAssertEqual(more.traces.map(\.title), ["Again", "While shut"])
        shut.forget(History.identity(for: page(7)))
        let without = await shut.page(HistoryQuery("reading/7 site7.example"))
        XCTAssertEqual(without.traces.count, 0, "forgotten, though the file still has it")

        try open(Store.folder)
        shut.flush()
        let again = history()
        let all = await every(again)
        XCTAssertEqual(all.count, 301)
        XCTAssertEqual(all.prefix(2).map(\.title), ["Again", "While shut"])
        again.retire()
    }

    /// A file that can't be opened just now isn't a damaged one.
    func testAFileThatWontOpenIsLeftWhereItIs() async throws {
        try await written(2_600)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: long.path)
        let shut = history()
        let some = await every(shut)
        XCTAssertGreaterThan(some.count, 1_200, "history.json's, for now")
        XCTAssertTrue(left(stem).allSatisfy { !$0.lastPathComponent.contains("unreadable") })
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: long.path)
        shut.flush()
        let all = await every(shut)
        XCTAssertEqual(all.count, 2_600)
        shut.retire()
    }

    /// Made by a Lun newer than this one: not touched.
    func testANewerLunsFileIsLeftAlone() async throws {
        try await written(50)
        try sql("PRAGMA user_version = 9")
        let before = try Data(contentsOf: long)
        let history = history()
        history.record(address("https://older.example/"), title: "Older Lun")
        let all = await every(history)
        XCTAssertEqual(all.count, 51)
        history.flush()
        XCTAssertEqual(try Data(contentsOf: long), before)
        try sql("PRAGMA user_version = 1")
    }

    // MARK: - what a page is

    /// Two that are one page by a newer rule (thread K's team/api/ and
    /// team/api): their visits together, once.
    func testPagesThatBecomeOneAreMerged() async throws {
        let first = history()
        first.record(address("https://docs.example/team/api"), title: "Team API", at: ago(3))
        first.record(address("https://docs.example/team/api"), title: "Team API", at: ago(2))
        first.record(address("https://docs.example/other"), title: "Other", at: ago(4))
        first.flush()
        // As a rule that told a part of the page apart would have kept it.
        try sql("""
        INSERT INTO places (key, url, title, site, findable, door, count, last)
        SELECT key || '#part', NULL, 'Team API, later', site, 'team api, later', 0, 3, last + 86400 FROM places WHERE title = 'Team API'
        """)
        try sql("UPDATE places SET key = key || '#old' WHERE title = 'Other'")
        try sql("UPDATE about SET word = 'another rule' WHERE name = 'rule'")

        for _ in 0..<2 {
            let again = history()
            let all = await every(again)
            XCTAssertEqual(all.map(\.title), ["Team API, later", "Other"])
            XCTAssertEqual(all.map(\.count), [5, 1])
            XCTAssertEqual(all.map(\.key), ["https://docs.example/team/api", "https://docs.example/other"])
            again.flush()
        }
    }

    /// Every page under a site is counted for its front page too, for the
    /// address field. That isn't a visit there, and isn't listed as one.
    func testAFrontPageIsListedByItsOwnVisits() async throws {
        let first = history()
        first.record(address("https://news.example/"), title: "News", at: ago(10))
        for i in 0..<5 { first.record(address("https://news.example/story/\(i)"), title: "Story \(i)", at: ago(1).addingTimeInterval(Double(i))) }
        first.record(address("https://deep.example/only"), title: "Deep", at: ago(2))
        first.flush()
        for _ in 0..<2 {
            let again = history()
            let all = await every(again)
            XCTAssertEqual(all.count, 7, "no line for deep.example's front page")
            XCTAssertEqual(all.last?.title, "News")
            XCTAssertEqual(all.last?.count, 1)
            XCTAssertEqual(try XCTUnwrap(all.last).last.timeIntervalSince1970, ago(10).timeIntervalSince1970, accuracy: 60)
            again.flush()
        }
    }

    /// A title that lands after its page, and one that never stops changing.
    func testTitlesFollowTheirPageWithoutAWriteForEach() async throws {
        let history = history()
        let inbox = address("https://mail.example/inbox")
        history.record(inbox, title: "")
        history.retitle(inbox, "Inbox")
        let landed = await every(history)
        XCTAssertEqual(landed.map(\.title), ["Inbox"])

        let log = long.path + "-wal"
        func size() -> Int { ((try? files.attributesOfItem(atPath: log))?[.size] as? Int) ?? 0 }
        let before = size()
        for i in 1...30 { history.retitle(inbox, "Inbox (\(i))") }
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertEqual(size(), before, "nothing written for a count that ticks")
        let now = await history.page(HistoryQuery("inbox (30)"))
        XCTAssertEqual(now.traces.map(\.title), ["Inbox (30)"], "but it is found by it")
        history.retitle(inbox, "Inbox (31)")
        history.flush()
        let again = self.history()
        let kept = await every(again)
        XCTAssertEqual(kept.map(\.title), ["Inbox (31)"])
        again.retire()
    }

    // MARK: - a year

    func testAPageGoesAfterAYearUnlessItIsWanted() async throws {
        // 100 from before the year, 20 of them in history.json too.
        let old = (0..<100).map { History.Place(url: address("https://old.example/\($0)"), title: "Old \($0)", count: 1, last: ago(400)) }
        let recent = (0..<3_200).map { History.Place(url: page($0), title: "Recent \($0)", count: 1, last: ago(300 - Double($0) / 20)) }
        let history = history()
        // In the file as a year ago's visits are: an import leaves them.
        await history.ready()
        for one in old { history.long.hand(.take([one.page].compactMap { $0 })) }
        for one in old.prefix(20) { history.take(one.url, title: one.title, count: 50_000, last: one.last) }
        await history.take(recent)
        let before = await history.page(HistoryQuery("old"), limit: 500)
        XCTAssertEqual(before.traces.count, 100)
        history.flush()

        let again = self.history()
        let left = await again.page(HistoryQuery("old"), limit: 500)
        XCTAssertEqual(Set(left.traces.map(\.url)), Set(old.prefix(20).map(\.url)), "those history.json holds stay")
        let all = await every(again)
        XCTAssertEqual(all.count, 3_220)
        again.retire()
    }

    /// A clock years ahead makes everything older than a year.
    func testAWrongClockTakesNothing() async throws {
        let history = history()
        await history.ready()
        history.long.hand(.take((0..<3_500).compactMap { History.Place(url: page($0), title: "Reading \($0)", count: 1, last: ago(900 - Double($0) / 100)).page }))
        history.flush()
        let ahead = self.history()
        // The one visit made with that clock, and the next launch.
        ahead.record(address("https://now.example/"), title: "Now")
        ahead.flush()
        let again = self.history()
        let all = await every(again)
        XCTAssertEqual(all.count, 3_501)
        again.retire()
    }

    // MARK: - asking

    func testAStretchAtATimeMissesNoneAndRepeatsNone() async throws {
        let history = history()
        await history.ready()
        // An import's: by the hundred at one time.
        history.long.hand(.take((0..<1_000).compactMap { History.Place(url: page($0), title: "Page \($0)", count: 1, last: ago(Double($0 / 300))).page }))
        for query in [HistoryQuery(), HistoryQuery("page")] {
            var all: [History.Trace] = []
            while true {
                let next = await history.page(query, after: all.last, limit: 37)
                all += next.traces
                XCTAssertLessThanOrEqual(next.traces.count, 37)
                if !next.more { break }
            }
            XCTAssertEqual(all.count, 1_000)
            XCTAssertEqual(Set(all.map(\.key)).count, 1_000)
            XCTAssertEqual(all.map(\.last), all.map(\.last).sorted(by: >))
        }
        history.retire()
    }

    func testWordsSitesAndTimesNarrowIt() async throws {
        let history = history()
        history.record(address("https://www.baking.example/bread/rye"), title: "Rye bread at home", at: ago(40))
        history.record(address("https://www.baking.example/bread/rye"), title: "Rye bread at home", at: ago(30))
        history.record(address("https://baking.example/cakes"), title: "Cakes", at: ago(2))
        history.record(address("https://news.example/bread-prices"), title: "What bread costs", at: ago(1))
        history.record(address("https://other.example/100%25_sure"), title: "Sure", at: ago(1.5))
        func titles(_ query: HistoryQuery) async -> [String] { await history.page(query).traces.map(\.title) }

        let anyOrder = await titles(HistoryQuery("home RYE")), both = await titles(HistoryQuery("bread"))
        XCTAssertEqual(anyOrder, ["Rye bread at home"])
        XCTAssertEqual(both, ["What bread costs", "Rye bread at home"])
        let site = await titles(HistoryQuery(site: "baking.example"))
        XCTAssertEqual(site, ["Cakes", "Rye bread at home"], "with www and without")
        let percent = await titles(HistoryQuery("%_")), none = await titles(HistoryQuery("bread zebra"))
        XCTAssertEqual(percent, [], "as written, not as a pattern")
        XCTAssertEqual(none, [])
        let between = await titles(HistoryQuery(since: ago(35), until: ago(1.7)))
        XCTAssertEqual(between, ["Cakes", "Rye bread at home"])

        let counts = await history.counts([HistoryQuery(since: ago(3)), HistoryQuery(since: ago(35), until: ago(3)), HistoryQuery(since: ago(500), until: ago(100))])
        XCTAssertEqual(counts, [3, 1, 0])
        let mixed = await history.counts([HistoryQuery("bread"), HistoryQuery(site: "baking.example")])
        XCTAssertEqual(mixed, [2, 2])
        let most = await history.mostVisited(HistoryQuery(), limit: 2)
        XCTAssertEqual(most, [VisitedSite(host: "baking.example", visits: 3), VisitedSite(host: "news.example", visits: 1)])
        history.retire()
    }

    /// Typing asks at every key; what nobody waits for any longer isn't
    /// looked for.
    func testAnAskNobodyWaitsForIsntAnswered() async throws {
        try await written(10)
        let history = history()
        await history.ready()
        let held = DispatchSemaphore(value: 0)
        let busy = Task { await history.long.ask(0) { _ in held.wait(); return 1 } }
        try await Task.sleep(for: .milliseconds(50))
        let stale = Task { await history.page(HistoryQuery("reading")) }
        try await Task.sleep(for: .milliseconds(50))
        stale.cancel()
        let last = Task { await history.page(HistoryQuery("reading")) }
        held.signal()
        let first = await busy.value, nothing = await stale.value, found = await last.value
        XCTAssertEqual(first, 1)
        XCTAssertEqual(nothing, HistoryPage())
        XCTAssertEqual(found.traces.count, 10)
        history.retire()
    }

    // MARK: - nothing left behind

    /// Its profile deleted: gone, and asking doesn't bring it back.
    func testADeletedHistoryStaysGone() async throws {
        try await written(200)
        let history = history()
        history.record(address("https://last.example/"), title: "Last")
        history.retire()
        let after = await every(history)
        XCTAssertEqual(after, [])
        history.record(address("https://late.example/"), title: "Late")
        history.flush()
        Disk.drain()
        XCTAssertEqual(left(stem).map(\.lastPathComponent), [])

        try await written(200)
        XCTAssertGreaterThan(left(stem).count, 1)
        History.remove(stem + ".json")
        Disk.drain()
        XCTAssertEqual(left(stem).map(\.lastPathComponent), [], "one never opened in this run")
    }

    /// The day's copy goes before `retire` returns, however busy the file's
    /// queue is: a Lun that quits right after leaves none behind.
    func testADeletedHistorysCopyIsGoneAtOnce() {
        let begun = DispatchSemaphore(value: 0), on = DispatchSemaphore(value: 0)
        let dropped = OSAllocatedUnfairLock(initialState: 0)
        let history = LongHistory(file: long, copy: { keep in
            if keep { begun.signal(); on.wait() } else { dropped.withLock { $0 += 1 } }
        })
        history.hand(.catchUp([]), within: 0)
        XCTAssertEqual(begun.wait(timeout: .now() + 10), .success, "its queue is held in the copy")
        history.retire()
        XCTAssertEqual(dropped.withLock { $0 }, 1)
        on.signal()
        history.close()
        XCTAssertEqual(dropped.withLock { $0 }, 2, "and once more behind it")
    }

    /// Damaged where nobody has looked, and found to be so only when the file
    /// is written anew after something was forgotten: what was forgotten
    /// isn't left in the one set aside.
    func testDamageFoundAfterAForgettingLeavesNoneOfItAside() async throws {
        try await written(2_600, and: "hiddenword")
        var bytes = try Data(contentsOf: long)
        // The page of rows (13) with one of the oldest, which history.json
        // has no room for, so nothing asks for it at launch.
        let row = Data("Reading 100".utf8)
        let leaf = try XCTUnwrap(stride(from: 0, to: bytes.count, by: 4_096).first { bytes[$0] == 13 && bytes[$0..<$0 + 4_096].range(of: row) != nil })
        bytes.replaceSubrange(leaf..<leaf + 4_096, with: Data(repeating: 0x5A, count: 4_096))
        try bytes.write(to: long)

        let history = history()
        await history.ready()
        history.forget(History.identity(for: address("https://last.example/hiddenword")))
        history.flush()
        let all = await every(history)
        XCTAssertGreaterThan(all.count, 2_500)
        history.flush()
        Disk.drain()
        XCTAssertEqual(try holding("hiddenword"), [])
        // Its words can stand anywhere in that one: it goes whole.
        XCTAssertEqual(left(stem).filter { $0.lastPathComponent.contains(".unreadable-") }, [])
        XCTAssertEqual(try sql("PRAGMA integrity_check"), ["ok"])
        history.retire()
    }

    /// Cleared with another browser's history still on its way in: what is
    /// left of that doesn't land after it.
    func testAClearWhileAnImportComesInIsAClear() async throws {
        let history = history()
        let places = (0..<2_000).map { History.Place(url: page($0), title: "Brought \($0)", count: 2, last: ago(Double($0) / 100)) }
        let bringing = Task { await history.take(places) }
        while history.everything().isEmpty { await Task.yield() }
        XCTAssertLessThan(history.everything().count, 2_000, "in the middle of it, or this shows nothing")
        history.forget()
        await bringing.value
        XCTAssertEqual(history.everything().count, 0)
        let left = await every(history)
        XCTAssertEqual(left.count, 0)
        history.retire()
    }

    /// Cleared before it was even read: nothing is laid in again from the
    /// file it was cleared out of, and no dated copy of that is kept.
    func testAClearRightAfterLaunchReachesEveryFile() async throws {
        try write([Written("https://secret.example/oldsecret", "Oldsecret", last: ago(3))])
        let history = history()
        history.forget()
        let after = await every(history)
        XCTAssertEqual(after, [])
        history.flush()
        Disk.drain()
        XCTAssertEqual(try holding("oldsecret"), [])
        XCTAssertEqual(copies(), [])
        history.retire()
    }

    /// A stretch of time, one line, and a site, each with nothing of it left
    /// in any file.
    func testWhatIsForgottenIsInNoFile() async throws {
        try write([Written("https://before.example/longago", "Longago", last: ago(50)), Written("https://before.example/hourago", "Hourago", last: ago(0.02))])
        let history = history()
        await history.ready()
        for i in 0..<2_600 { history.record(address("https://site\(i).example/day/\(i)"), title: "Daybefore \(i)", at: ago(30).addingTimeInterval(Double(i))) }
        for i in 0..<300 { history.record(address("https://just\(i).example/lately"), title: "Lately \(i)", at: ago(0.01)) }
        history.record(address("https://one.example/oneline"), title: "Oneline", at: ago(20))
        for i in 0..<20 { history.record(address("https://www.wholesite.example/p/\(i)"), title: "Wholesite \(i)", at: ago(21)) }
        history.flush()
        XCTAssertFalse(try holding("just17.example").isEmpty, "there to be forgotten")

        history.forget(since: ago(0.05))
        history.forget(History.identity(for: address("https://one.example/oneline")))
        history.forget(site: "wholesite.example")
        let all = await every(history)
        XCTAssertEqual(all.count, 2_601)
        history.flush()
        Disk.drain()
        for word in ["just17.example", "Lately", "lately", "hourago", "Oneline", "oneline", "wholesite", "Wholesite"] {
            XCTAssertEqual(try holding(word), [], "\(word) is still in a file")
        }
        XCTAssertFalse(try holding("longago").isEmpty)
        let again = self.history()
        let kept = await every(again)
        XCTAssertEqual(kept.count, 2_601, "and not back after a launch")
        again.retire()
    }

    /// Cleared while its file turns out to be damaged: what is set aside
    /// had it all.
    func testAClearOfADamagedFileLeavesNoneOfItAside() async throws {
        try await written(400, and: "hiddenword")
        var bytes = try Data(contentsOf: long)
        bytes.replaceSubrange(16_384..<20_480, with: Data(repeating: 0x5A, count: 4_096))
        try bytes.write(to: long)

        let again = self.history()
        await again.ready()
        again.forget(since: ago(0.5))
        let all = await every(again)
        XCTAssertGreaterThan(all.count, 350)
        again.flush()
        Disk.drain()
        XCTAssertEqual(try holding("hiddenword"), [])
        again.retire()
    }

    func testAClearReachesEveryFile() async throws {
        try write([Written("https://secret.example/oldsecret", "Oldsecret", last: ago(3))])
        let history = history()
        for i in 0..<2_600 { history.record(page(i), title: "Secretword \(i)", at: ago(2).addingTimeInterval(Double(i))) }
        history.flush()
        history.forget()
        let after = await every(history)
        XCTAssertEqual(after.count, 0)
        history.flush()
        for word in ["Secretword", "Oldsecret", "oldsecret", "site17.example", "reading/"] {
            XCTAssertEqual(try holding(word), [], "\(word) is still in a file")
        }
        history.record(address("https://after.example/"), title: "After")
        history.flush()
        let again = self.history()
        let left = await every(again)
        XCTAssertEqual(left.map(\.title), ["After"])
        again.retire()
    }
}
