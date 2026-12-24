import Foundation
import XCTest
@testable import Search

/// Bookmarks and a list that is old, short, or cut into several records
/// (#1743). The bookmarks are one record, and the latest one wins whole: a
/// device that lost its list, or never read the newest, stamps what it has
/// now and took the rest away everywhere. Here a Mac and its iCloud agree
/// on twenty bookmarks first; then a phone's list comes. Nothing here says
/// how the two are told apart, only what must be left afterwards.
@MainActor
final class ICloudStaleBookmarksTests: XCTestCase {
    private typealias FakeEngine = ICloudSyncTests.FakeEngine
    private typealias FakeMac = ICloudSyncTests.FakeMac

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    // MARK: - stand-ins

    private func settings() -> UserDefaults {
        let suite = "icloud-tests-\(UUID().uuidString)"
        suites.append(suite)
        return UserDefaults(suiteName: suite)!
    }

    private func temporary(_ ending: String = "") -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)\(ending)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A Mac over an engine whose answers the test gives.
    private func make(_ mac: FakeMac, _ engine: FakeEngine, file: URL? = nil, defaults: UserDefaults? = nil) -> ICloudSync {
        let sync = ICloudSync(local: mac, defaults: defaults ?? settings(), file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        engine.sync = sync
        return sync
    }

    /// A Mac that has joined, `marks` taken by iCloud: what both agree on.
    private func agreed(_ marks: [Bookmark], file: URL? = nil) async -> (mac: FakeMac, engine: FakeEngine, sync: ICloudSync) {
        let mac = FakeMac(), engine = FakeEngine()
        mac.marks = marks
        let sync = make(mac, engine, file: file)
        sync.turnOn()
        await sync.join()
        XCTAssertTrue(sync.joined)
        engine.saved = []
        return (mac, engine, sync)
    }

    /// A Mac over a folder standing for iCloud.
    private func device(_ mac: FakeMac, _ folder: URL) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
        let engine = ICloudFolderEngine(folder: folder)
        let sync = ICloudSync(local: mac, defaults: settings(), file: nil, available: true) { owner, _ in
            engine.owner = owner
            return engine
        }
        return (sync, engine)
    }

    /// A launch with sync on, and a ledger that joined and last read or
    /// wrote `values` an hour ago.
    private func launched(_ mac: FakeMac, _ engine: FakeEngine, _ values: [String: [Bookmark]],
                          unsent: Set<String>? = nil) throws -> ICloudSync {
        var saved = ICloudLedger()
        saved.joined = true
        saved.folders = true
        saved.unsent = unsent
        for (key, marks) in values {
            saved.values[key] = ICloudMerge.canonical(json(marks))
            saved.at[key] = Date(timeIntervalSinceNow: -3600)
        }
        let file = temporary(".json")
        try JSONEncoder().encode(saved).write(to: file)
        return launched(mac, engine, file)
    }

    private func launched(_ mac: FakeMac, _ engine: FakeEngine, _ file: URL) -> ICloudSync {
        let defaults = settings()
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = make(mac, engine, file: file, defaults: defaults)
        sync.start()
        return sync
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    // MARK: - lists

    private func site(_ name: String) -> Bookmark { Bookmark.site(name, URL(string: "https://\(name).example/")!) }

    /// Twenty sites: twelve loose, five in one folder, three in another.
    private func twenty() -> [Bookmark] {
        let sites = (1...20).map { site("s\($0)") }
        return Array(sites[..<12]) + [Bookmark.folder("Reading", Array(sites[12..<17])), Bookmark.folder("Old", Array(sites[17...]))]
    }

    private func json(_ marks: [Bookmark]) -> Data { ICloudMerge.encode(marks)! }

    /// Every site by name, sorted, twice when it is there twice.
    private func names(_ marks: [Bookmark]) -> [String] {
        Bookmarks.urls(marks).compactMap { $0.host()?.replacingOccurrences(of: ".example", with: "") }.sorted()
    }

    /// What this Mac last wrote or read, the list the other devices get.
    private func upstairs(_ sync: ICloudSync) -> [String] {
        names(sync.outgoing("bookmarks").flatMap { ICloudMerge.decode([Bookmark].self, $0.data) } ?? [])
    }

    private func ahead(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceNow: seconds) }

    // MARK: - a phone that lost its list

    /// The report: the phone's own list was empty, its sync metadata still
    /// there, and it bookmarked one page. That one record is the newest,
    /// and nobody deleted the twenty it lacks. Its clock is ahead as well:
    /// what goes back up must be later still, or the phone would answer
    /// with its one bookmark again.
    func testAListOfOneFromAPhoneThatLostItsOwnTakesNothingAway() async throws {
        let marks = twenty()
        let (mac, engine, sync) = await agreed(marks)
        let theirs = ahead(300)
        sync.arrived("bookmarks", data: json([site("new")]), at: theirs, fields: nil)
        let all = (names(marks) + ["new"]).sorted()
        XCTAssertEqual(names(mac.marks), all, "twenty and the new one")
        sync.publish()
        XCTAssertTrue(engine.saved.contains("bookmarks"), "and iCloud gets them back")
        XCTAssertEqual(upstairs(sync), all)
        XCTAssertGreaterThan(try XCTUnwrap(sync.outgoing("bookmarks")).at, theirs)
    }

    /// The same list, met when this Mac sends a bookmark of its own.
    func testAListOfOneHandedBackWithAConflictTakesNothingAway() async {
        let marks = twenty()
        let (mac, engine, sync) = await agreed(marks)
        engine.accepts = false
        mac.marks.append(site("mine"))
        sync.publish()
        sync.conflict("bookmarks", serverData: json([site("new")]), serverAt: ahead(60), fields: nil)
        let all = (names(marks) + ["mine", "new"]).sorted()
        XCTAssertEqual(names(mac.marks), all)
        XCTAssertEqual(upstairs(sync), all)
    }

    /// An old list, not an empty one: the phone has eight of the twenty,
    /// changed none, and wrote them stamped now.
    func testAnOldListWithANewStampTakesNothingAway() async {
        let marks = twenty()
        let (mac, _, sync) = await agreed(marks)
        sync.arrived("bookmarks", data: json(Array(marks[..<8])), at: ahead(5), fields: nil)
        XCTAssertEqual(names(mac.marks), names(marks))
        sync.publish()
        XCTAssertEqual(upstairs(sync), names(marks))
    }

    // MARK: - a change on each side

    /// A bookmark added on each device while the two were apart: fetched,
    /// or handed back with a conflict, whichever was stamped later.
    func testABookmarkAddedOnEachDeviceIsKept() async {
        for conflict in [false, true] {
            for newer in [true, false] {
                let which = "\(conflict ? "conflict" : "fetched"), theirs \(newer ? "newer" : "older")"
                let marks = twenty()
                let (mac, engine, sync) = await agreed(marks)
                engine.accepts = false
                mac.marks.append(site("mine"))
                sync.publish()
                let theirs = json(marks + [site("theirs")]), at = ahead(newer ? 60 : -60)
                if conflict {
                    sync.conflict("bookmarks", serverData: theirs, serverAt: at, fields: nil)
                } else {
                    sync.arrived("bookmarks", data: theirs, at: at, fields: nil)
                }
                let all = (names(marks) + ["mine", "theirs"]).sorted()
                XCTAssertEqual(names(mac.marks), all, which)
                XCTAssertEqual(upstairs(sync), all, which)
            }
        }
    }

    /// Added here a moment ago, still inside the two seconds before it is
    /// offered: the ledger has never heard of it.
    func testABookmarkNotYetOfferedIsKeptWhenAListComes() async {
        let marks = twenty()
        let (mac, _, sync) = await agreed(marks)
        mac.marks.append(site("mine"))
        sync.arrived("bookmarks", data: json(marks + [site("theirs")]), at: ahead(5), fields: nil)
        XCTAssertEqual(names(mac.marks), (names(marks) + ["mine", "theirs"]).sorted())
    }

    /// Two whole ICloudSyncs over one folder standing for iCloud, each
    /// adding one: whichever's record gets there first.
    func testTwoMacsAddingOneEachKeepBoth() async throws {
        for officeFirst in [false, true] {
            let which = "\(officeFirst ? "the second" : "the first") Mac's record there first"
            let folder = temporary(), marks = twenty()
            let home = FakeMac(), office = FakeMac()
            home.marks = marks
            let a = device(home, folder), b = device(office, folder)
            a.sync.turnOn()
            await a.sync.join()
            a.engine.flush()
            b.sync.turnOn()
            await b.sync.join()
            b.engine.flush()
            XCTAssertEqual(names(office.marks), names(marks), which)

            home.marks.append(site("home"))
            a.sync.publish()
            office.marks.append(site("office"))
            b.sync.publish()
            if officeFirst { b.engine.flush(); a.engine.flush() } else { a.engine.flush(); b.engine.flush() }
            for _ in 0..<2 {
                try await b.engine.fetch()
                b.engine.flush()
                try await a.engine.fetch()
                a.engine.flush()
            }
            let all = (names(marks) + ["home", "office"]).sorted()
            XCTAssertEqual(names(home.marks), all, "the first Mac, \(which)")
            XCTAssertEqual(names(office.marks), all, "the second Mac, \(which)")
            a.sync.turnOff()
            b.sync.turnOff()
        }
    }

    /// Deleted here, one added there without having heard of it: adding
    /// the two lists together would bring the deleted one back.
    func testABookmarkDeletedHereStaysDeletedWhenTheOtherDeviceAddsOne() async {
        let marks = twenty()
        let (mac, engine, sync) = await agreed(marks)
        engine.accepts = false
        mac.marks.removeFirst()
        sync.publish()
        sync.arrived("bookmarks", data: json(marks + [site("theirs")]), at: ahead(5), fields: nil)
        XCTAssertEqual(names(mac.marks), (names(Array(marks.dropFirst())) + ["theirs"]).sorted())
    }

    /// Renamed here, one added there.
    func testANameChangedHereIsKeptWhenTheOtherDeviceAddsOne() async {
        let marks = twenty()
        let (mac, engine, sync) = await agreed(marks)
        engine.accepts = false
        mac.marks[0].title = "Mine now"
        sync.publish()
        sync.arrived("bookmarks", data: json(marks + [site("theirs")]), at: ahead(5), fields: nil)
        XCTAssertEqual(mac.marks.first { $0.id == marks[0].id }?.title, "Mine now")
        XCTAssertTrue(names(mac.marks).contains("theirs"))
    }

    // MARK: - this Mac is the one with the old list

    /// A launch whose bookmarks.json holds eight of the twenty the ledger
    /// last had: an old copy put back, or a write that never landed. As
    /// with an empty one, nobody deleted the rest.
    func testAnOldBookmarksFileAtLaunchIsFilledFromTheLastList() async throws {
        let marks = twenty(), mac = FakeMac(), engine = FakeEngine()
        mac.marks = Array(marks[..<8])
        let sync = try launched(mac, engine, ["bookmarks": marks])
        await until { engine.fetches > 0 }
        sync.publish()
        XCTAssertEqual(names(mac.marks), names(marks))
        XCTAssertEqual(upstairs(sync), names(marks), "the eight never go up as the whole list")
        sync.turnOff()
    }

    /// One fewer than the ledger has is one deleted just before a crash:
    /// it goes up. Passes without the fix, and must after it.
    func testOneBookmarkDeletedJustBeforeACrashStaysDeleted() async throws {
        let marks = twenty(), mac = FakeMac(), engine = FakeEngine()
        mac.marks = Array(marks.dropFirst())
        let sync = try launched(mac, engine, ["bookmarks": marks])
        await until { engine.fetches > 0 }
        sync.publish()
        XCTAssertEqual(names(mac.marks), names(Array(marks.dropFirst())))
        XCTAssertEqual(upstairs(sync), names(Array(marks.dropFirst())))
        sync.turnOff()
    }

    /// Most of them deleted by hand just before quitting: the quit keeps
    /// that list as offered, so the next launch doesn't take it for a file
    /// that didn't load. Passes without the fix, and must after it.
    func testMostDeletedByHandJustBeforeQuittingStayDeleted() async {
        let marks = twenty(), file = temporary(".json")
        let left = Array(marks[..<8])
        let (mac, engine, sync) = await agreed(marks, file: file)
        engine.accepts = false
        mac.marks = left
        NotificationCenter.default.post(name: Bookmarks.saved, object: nil)
        sync.flush()

        let next = FakeEngine()
        let again = launched(mac, next, file)
        await until { next.fetches > 0 }
        again.publish()
        XCTAssertEqual(names(mac.marks), names(left))
        XCTAssertEqual(upstairs(again), names(left))
        again.turnOff()
        sync.turnOff()
    }

    // MARK: - deletions still carry

    /// One deleted on another device, then a folder of three: gone here,
    /// and not sent back. Passes without the fix, and must after it.
    func testWhatIsDeletedOnAnotherDeviceGoesHere() async {
        let marks = twenty()
        let (mac, engine, sync) = await agreed(marks)
        let one = Array(marks.dropFirst())
        sync.arrived("bookmarks", data: json(one), at: ahead(5), fields: nil)
        XCTAssertEqual(names(mac.marks), names(one))
        let folder = Array(one.dropLast())
        sync.arrived("bookmarks", data: json(folder), at: ahead(10), fields: nil)
        XCTAssertEqual(mac.marks, folder)
        sync.publish()
        XCTAssertEqual(engine.saved, [])
    }

    /// The only bookmark there was, deleted on another device: an empty
    /// list, and still a deletion. Passes without the fix, and must after.
    func testTheOnlyBookmarkDeletedOnAnotherDeviceGoesHere() async {
        let (mac, engine, sync) = await agreed([site("only")])
        sync.arrived("bookmarks", data: json([]), at: ahead(5), fields: nil)
        XCTAssertEqual(mac.marks, [])
        sync.publish()
        XCTAssertEqual(engine.saved, [])
    }

    // MARK: - a list in several records

    // The iPhone cuts a list too big for one record: `bookmarks` is the
    // first part, `bookmarks.2` the next. A folder that goes on in the next
    // part is there again under the same id.

    private struct Stored: Codable {
        var data: Data
        var at: Date
    }

    /// The twenty cut inside the folder Reading.
    private func cut(_ marks: [Bookmark]) -> (first: [Bookmark], second: [Bookmark]) {
        var begun = marks[12], rest = marks[12]
        begun.children = Array(marks[12].children![..<2])
        rest.children = Array(marks[12].children![2...])
        return (Array(marks[..<12]) + [begun], [rest, marks[13]])
    }

    private func write(_ marks: [Bookmark], as key: String, at: Date, in folder: URL) throws {
        try JSONEncoder().encode(Stored(data: json(marks), at: at)).write(to: folder.appendingPathComponent(key + ".json"))
    }

    /// The records in the folder as a device that knows the parts reads
    /// them: in order, a folder in two of them one folder.
    private func read(_ folder: URL) throws -> [Bookmark] {
        func together(_ nodes: [Bookmark]) -> [Bookmark] {
            var out: [Bookmark] = []
            for node in nodes {
                if node.isFolder, let at = out.firstIndex(where: { $0.id == node.id }) {
                    out[at].children = together((out[at].children ?? []) + (node.children ?? []))
                } else {
                    out.append(node)
                }
            }
            return out
        }
        let parts = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .compactMap { name -> (Int, String)? in
                let key = name.replacingOccurrences(of: ".json", with: "")
                if key == "bookmarks" { return (1, name) }
                guard key.hasPrefix("bookmarks."), let part = Int(key.dropFirst("bookmarks.".count)) else { return nil }
                return (part, name)
            }
            .sorted { $0.0 < $1.0 }
        return together(try parts.flatMap { part -> [Bookmark] in
            let stored = try JSONDecoder().decode(Stored.self, from: Data(contentsOf: folder.appendingPathComponent(part.1)))
            return try JSONDecoder().decode([Bookmark].self, from: stored.data)
        })
    }

    /// One added on the phone made the list too big for one record, and it
    /// came back as two: all of it is still here.
    func testAListThatComesInTwoRecordsIsReadWhole() async throws {
        let marks = twenty(), parts = cut(marks)
        let (mac, engine, sync) = await agreed(marks)
        engine.cloud = [("bookmarks", json(parts.first), ahead(5)),
                        ("bookmarks.2", json(parts.second + [site("new")]), ahead(5))]
        try await engine.fetch()
        XCTAssertEqual(names(mac.marks), (names(marks) + ["new"]).sorted())
        XCTAssertEqual(mac.marks.filter { $0.title == "Reading" }.count, 1, "one folder, not one for each record")
        sync.turnOff()
    }

    /// A Mac turned on where the list is already in two records.
    func testAMacJoiningReadsAListInTwoRecordsWhole() async {
        let marks = twenty(), parts = cut(marks)
        let mac = FakeMac(), engine = FakeEngine()
        engine.cloud = [("bookmarks", json(parts.first), ahead(-60)), ("bookmarks.2", json(parts.second), ahead(-60))]
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        XCTAssertEqual(names(mac.marks), names(marks))
        sync.turnOff()
    }

    /// The Mac writes over a list in two records: whoever reads them both
    /// then finds each bookmark once, and nothing this Mac deleted.
    func testWhatTheMacWritesOverTwoRecordsSaysEachBookmarkOnce() async throws {
        let marks = twenty(), parts = cut(marks), folder = temporary(), mac = FakeMac()
        mac.marks = marks
        let (sync, engine) = device(mac, folder)
        sync.turnOn()
        await sync.join()
        engine.flush()
        // The phone's clock is behind: this Mac's list counts as the newer.
        try write(parts.first, as: "bookmarks", at: ahead(-60), in: folder)
        try write(parts.second, as: "bookmarks.2", at: ahead(-60), in: folder)
        try await engine.fetch()
        engine.flush()
        XCTAssertEqual(names(mac.marks), names(marks))
        XCTAssertEqual(names(try read(folder)), names(marks), "each of them once")

        // The last folder, which the second record holds, deleted here.
        mac.marks.removeLast()
        sync.publish()
        engine.flush()
        XCTAssertEqual(names(try read(folder)), names(Array(marks.dropLast())), "and what is deleted here is gone")
        sync.turnOff()
    }

    /// A Mac that took the first record for the whole list, before it knew
    /// better, kept the second in its ledger, set aside: what is in it
    /// comes back.
    func testAMacThatTookTheFirstRecordForTheWholeGetsTheRestBack() async throws {
        let marks = twenty(), parts = cut(marks), mac = FakeMac(), engine = FakeEngine()
        mac.marks = parts.first
        let sync = try launched(mac, engine, ["bookmarks": parts.first, "bookmarks.2": parts.second])
        await until { engine.fetches > 0 }
        XCTAssertEqual(names(mac.marks), names(marks))
        sync.turnOff()
    }

    /// Cut again on the phone, one record fewer: the second is deleted
    /// there, what was in it is in the first, and nothing goes back up.
    func testAListThatComesBackInOneRecordIsWhole() async throws {
        let marks = twenty(), parts = cut(marks)
        let mac = FakeMac(), engine = FakeEngine()
        engine.cloud = [("bookmarks", json(parts.first), ahead(-60)), ("bookmarks.2", json(parts.second), ahead(-60))]
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        engine.saved = []
        engine.cloud = [("bookmarks", json(Array(marks.dropFirst())), ahead(5))]
        engine.gone = ["bookmarks.2"]
        try await engine.fetch()
        XCTAssertEqual(names(mac.marks), names(Array(marks.dropFirst())))
        sync.publish()
        XCTAssertEqual(engine.saved, [])
        sync.turnOff()
    }

    /// A list past what one record holds goes up in as many as it takes,
    /// each under that, and only one of them again after an edit.
    func testAListTooBigForOneRecordGoesUpInSeveral() async throws {
        let sites = (0..<9000).map { site("s\($0)-" + String(repeating: "x", count: 40)) }
        let marks = Array(sites[..<20]) + [Bookmark.folder("Big", Array(sites[20...])), site("last")]
        let mac = FakeMac(), engine = FakeEngine()
        mac.marks = marks
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        let keys = Set(engine.saved.filter { $0.hasPrefix("bookmarks") }).sorted()
        XCTAssertGreaterThan(keys.count, 1)
        let sent = Dictionary(uniqueKeysWithValues: keys.map { ($0, sync.outgoing($0)!.data) })
        XCTAssertTrue(sent.values.allSatisfy { $0.count < 720_000 }, "\(sent.mapValues(\.count))")
        XCTAssertEqual(ICloudMerge.bookmarks(in: sent), marks, "and says the same list, in its order")

        engine.saved = []
        // As long as it was, so it is cut where it was.
        mac.marks[0].title = marks[0].title.uppercased()
        sync.publish()
        XCTAssertEqual(engine.saved, ["bookmarks"])
        // Most of it deleted here: in the first again, and the others
        // emptied. Deleted, one could take with it what another device had
        // just put in it.
        mac.marks = Array(marks[..<20])
        sync.publish()
        XCTAssertEqual(engine.deleted, [])
        XCTAssertTrue(keys.dropFirst().allSatisfy { sync.outgoing($0)?.data == Data("[]".utf8) })
        XCTAssertEqual(upstairs(sync), names(Array(marks[..<20])))
        sync.turnOff()
    }

    /// One under what a record holds is the one record it always was, so a
    /// Lun that knows only that still has all of it.
    func testAListThatFitsStaysOneRecord() throws {
        let marks = [Bookmark.folder("Big", (0..<5500).map { site("s\($0)-" + String(repeating: "x", count: 30)) })]
        let whole = try XCTUnwrap(ICloudMerge.canonical(json(marks)))
        XCTAssertGreaterThan(whole.count, 700_000)
        XCTAssertLessThan(whole.count, 900_000)
        XCTAssertEqual(ICloudMerge.split(bookmarks: whole), [whole])
    }

    /// Two devices cut the list in different places: some of one's records
    /// land beside the other's, and a bookmark is in neither. Not deleted.
    func testABookmarkInNeitherOfTwoDevicesRecordsIsKept() async throws {
        let marks = twenty(), parts = cut(marks)
        let mac = FakeMac(), engine = FakeEngine()
        engine.cloud = [("bookmarks", json(parts.first), ahead(-60)), ("bookmarks.2", json(parts.second), ahead(-60))]
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        // An edit here is on its way when the phone's first record comes,
        // without the last loose one, which its second has.
        engine.accepts = false
        mac.marks[0].title = "Mine"
        sync.publish()
        var short = parts.first
        short.remove(at: 11)
        engine.cloud = [("bookmarks", json(short), ahead(5))]
        try await engine.fetch()
        XCTAssertEqual(names(mac.marks), names(marks))
        XCTAssertEqual(mac.marks[0].title, "Mine")
        sync.turnOff()
    }

    // MARK: - the line between lost and deleted

    /// Three gone, and half: lost. Two of two, or nine of twenty: deleted.
    func testThreeAndHalfIsTheLine() {
        let marks = twenty(), four = (1...4).map { site("f\($0)") }
        XCTAssertTrue(ICloudMerge.isLost(marks, in: []))
        XCTAssertTrue(ICloudMerge.isLost(marks, in: Array(marks[..<10])))
        XCTAssertFalse(ICloudMerge.isLost(marks, in: Array(marks[..<11])))
        XCTAssertTrue(ICloudMerge.isLost(Array(four[..<3]), in: []))
        XCTAssertTrue(ICloudMerge.isLost(four, in: Array(four[..<1])))
        XCTAssertFalse(ICloudMerge.isLost(four, in: Array(four[..<2])), "half, but only two")
        XCTAssertFalse(ICloudMerge.isLost(Array(four[..<2]), in: []))
        XCTAssertFalse(ICloudMerge.isLost([], in: four))
        // Brought in again from a file: every id is new, no page is gone.
        XCTAssertFalse(ICloudMerge.isLost(four, in: four.map { site($0.title) }))
    }

    /// Emptied on another device: from three bookmarks up they come back,
    /// there too.
    func testAListEmptiedElsewhereComesBackFromThreeUp() async {
        for count in [2, 3] {
            let marks = (1...count).map { site("e\($0)") }
            let (mac, engine, sync) = await agreed(marks)
            sync.arrived("bookmarks", data: json([]), at: ahead(5), fields: nil)
            XCTAssertEqual(mac.marks, count == 3 ? marks : [])
            XCTAssertEqual(engine.saved, count == 3 ? ["bookmarks"] : [])
        }
    }

    // MARK: - no list iCloud last had

    /// The first time sync is on, with an old list on either side: nothing
    /// is known to be deleted, so nothing is.
    func testJoiningWithAnOldListOnEitherSideTakesNothingAway() async {
        let marks = twenty()
        for (here, there) in [(Array(marks[..<8]), marks), (marks, Array(marks[..<8])), (marks, [])] {
            let mac = FakeMac(), engine = FakeEngine()
            mac.marks = here
            engine.cloud = [("bookmarks", json(there), ahead(60))]
            let sync = make(mac, engine)
            sync.turnOn()
            await sync.join()
            XCTAssertEqual(names(mac.marks), names(marks), "\(here.count) here, \(there.count) there")
            XCTAssertEqual(upstairs(sync), names(marks))
            XCTAssertEqual(mac.kept, [], "nothing was taken away")
            sync.turnOff()
        }
    }

    /// The first launch after 0.6.11, whose ledger has no list iCloud last
    /// had: the last one read or written stands in. An old list then takes
    /// nothing away, and one deletion still carries.
    func testTheFirstLaunchAfterAnUpdateGoesByTheLastListKept() async throws {
        let marks = twenty()
        for (there, left) in [(Array(marks[..<8]), marks), (Array(marks.dropFirst()), Array(marks.dropFirst()))] {
            let mac = FakeMac(), engine = FakeEngine()
            mac.marks = marks
            engine.cloud = [("bookmarks", json(there), ahead(5))]
            let sync = try launched(mac, engine, ["bookmarks": marks])
            XCTAssertNotNil(sync.ledger.bookmarksBase)
            await until { engine.fetches > 0 }
            XCTAssertEqual(names(mac.marks), names(left))
            sync.turnOff()
        }
    }

    /// Updated with an edit still on its way up: the ledger's list may hold
    /// what iCloud never had, and a list without it says nothing about it.
    func testAnUpdateWithABookmarkStillToGoUpKeepsIt() async throws {
        let marks = twenty(), mac = FakeMac(), engine = FakeEngine()
        engine.accepts = false
        mac.marks = marks + [site("unsent")]
        engine.cloud = [("bookmarks", json(marks + [site("theirs")]), ahead(5))]
        let sync = try launched(mac, engine, ["bookmarks": mac.marks], unsent: ["bookmarks"])
        await until { engine.fetches > 0 && names(mac.marks).contains("theirs") }
        XCTAssertEqual(names(mac.marks), (names(marks) + ["theirs", "unsent"]).sorted())
        sync.turnOff()
    }

    /// Off and on again, or another account: what iCloud had before says
    /// nothing about what it has now.
    func testOffAndOnAgainOrAnotherAccountForgetsWhatICloudHad() async {
        let marks = twenty()
        for account in [false, true] {
            let (mac, engine, sync) = await agreed(marks)
            XCTAssertNotNil(sync.ledger.bookmarksBase?["bookmarks"])
            if account { sync.accountChanged(.signedOut) } else { sync.turnOff() }
            XCTAssertNil(sync.ledger.bookmarksBase)
            // Meanwhile one filed here in a folder both have. What iCloud
            // has now is some other list.
            mac.marks[12].children?.append(site("meanwhile"))
            engine.cloud = [("bookmarks", json([marks[0], marks[12], site("other")]), ahead(5))]
            if account { sync.accountChanged(.signedIn) } else { sync.turnOn() }
            await until { sync.joined }
            XCTAssertEqual(names(mac.marks), (names(marks) + ["meanwhile", "other"]).sorted())
            XCTAssertEqual(upstairs(sync), names(mac.marks))
            sync.turnOff()
        }
    }

    // MARK: - no writes without end

    /// A device on the older rule, that takes and keeps the latest list
    /// whole, sends an old one again and again: each is answered once, by
    /// a list it takes for the newer, whatever its clock says.
    func testAnOldListSentAgainAndAgainIsAnsweredOnceEachTime() async throws {
        let marks = twenty()
        let (mac, engine, sync) = await agreed(marks)
        var stamp = ahead(86_400)
        for _ in 0..<5 {
            engine.saved = []
            sync.arrived("bookmarks", data: json(Array(marks[..<8])), at: stamp, fields: nil)
            XCTAssertEqual(engine.saved, ["bookmarks"])
            let answer = try XCTUnwrap(sync.outgoing("bookmarks"))
            XCTAssertGreaterThan(answer.at, stamp, "or that device would send its own over it")
            // That device has it now; ours comes back as our own fetch.
            sync.arrived("bookmarks", data: answer.data, at: answer.at, fields: nil)
            sync.publish()
            XCTAssertEqual(engine.saved, ["bookmarks"], "and that is all")
            stamp = answer.at.addingTimeInterval(1)
        }
        XCTAssertEqual(mac.marks, marks)
        XCTAssertEqual(mac.kept, [])
    }

    // MARK: - one bookmark, both sides

    private func merge(_ theirs: [Bookmark], _ ours: [Bookmark], _ base: [Bookmark], theirsNewer: Bool = true) -> [Bookmark] {
        ICloudMerge.merge(bookmarks: theirs, ours: ours, base: base, theirsNewer: theirsNewer)
    }

    func testEachChangeToOneBookmarkIsKeptAndTheNewerWinsOnlyTheSameOne() {
        let base = twenty()
        var ours = base, theirs = base
        // The first: renamed here, another address there.
        ours[0].title = "Ours"
        theirs[0].url = "https://moved.example/"
        // The second: renamed on both.
        ours[1].title = "Ours too"
        theirs[1].title = "Theirs too"
        for newer in [true, false] {
            let met = merge(theirs, ours, base, theirsNewer: newer)
            XCTAssertEqual(met[0].title, "Ours")
            XCTAssertEqual(met[0].url, "https://moved.example/")
            XCTAssertEqual(met[1].title, newer ? "Theirs too" : "Ours too")
            XCTAssertEqual(met.map(\.id), base.map(\.id), "and the order stands")
        }
    }

    func testAMoveIsKeptAndOneOnBothSidesIsTheNewers() {
        let base = twenty()
        func moved(_ id: UUID, to folder: Int) -> [Bookmark] {
            var list = base
            let node = list.remove(at: list.firstIndex { $0.id == id }!)
            list[folder].children!.append(node)
            return list
        }
        // Into Reading here, into Old there; both are one lower once the
        // site has left the top.
        let id = base[0].id, ours = moved(id, to: 11), theirs = moved(id, to: 12)
        func holds(_ list: [Bookmark], _ name: String) -> Bool {
            list.first { $0.title == name }?.children?.contains { $0.id == id } == true
        }
        XCTAssertTrue(holds(merge(base, ours, base), "Reading"), "moved here only")
        XCTAssertTrue(holds(merge(theirs, base, base, theirsNewer: false), "Old"), "moved there only")
        for newer in [true, false] {
            let met = merge(theirs, ours, base, theirsNewer: newer)
            XCTAssertTrue(holds(met, newer ? "Old" : "Reading"))
            XCTAssertEqual(names(met), names(base), "in one place")
        }
    }

    func testAnEditOrAMoveBeatsADeletionAndNothingGoesWithItsFolder() {
        let base = twenty()
        // Renamed here, deleted there.
        var ours = base
        ours[0].title = "Still wanted"
        XCTAssertEqual(merge(Array(base.dropFirst()), ours, base).first { $0.id == base[0].id }?.title, "Still wanted")
        // Filed here in a folder deleted there: at the top.
        ours = base
        ours[13].children!.append(site("filed"))
        let met = merge(Array(base.dropLast()), ours, base)
        XCTAssertEqual(names(met), (names(Array(base.dropLast())) + ["filed"]).sorted())
        XCTAssertTrue(met.contains { $0.title == "filed" })
        // Two folders, each put in the other.
        let a = Bookmark.folder("A", [site("a")]), b = Bookmark.folder("B", [site("b")])
        var aInB = b, bInA = a
        aInB.children!.append(a)
        bInA.children!.append(b)
        XCTAssertEqual(names(merge([aInB], [bInA], [a, b])), ["a", "b"])
    }

    func testTheOrderIsTheOneOfTheSideThatChangedIt() {
        let one = site("one"), two = site("two"), three = site("three"), new = site("new")
        let base = [one, two, three]
        for newer in [true, false] {
            XCTAssertEqual(merge([three, two, one], base + [new], base, theirsNewer: newer).map(\.title),
                           ["three", "new", "two", "one"], "sorted there, one added here after three")
            XCTAssertEqual(merge([one, new, two, three], [three, two, one], base, theirsNewer: newer).map(\.title),
                           ["three", "two", "one", "new"], "sorted here, one added there after one")
        }
    }

    /// One page bookmarked on both since: iCloud's stays, so that every
    /// device lets the same one go. Two of a page there already stay two.
    func testAPageBookmarkedOnBothSidesIsOneBookmark() {
        let base = twenty(), theirs = site("same"), ours = site("same")
        for newer in [true, false] {
            let met = merge(base + [theirs], base + [ours], base, theirsNewer: newer)
            XCTAssertEqual(met.filter { $0.title == "same" }.map(\.id), [theirs.id])
        }
        let twice = base + [Bookmark.site("again", base[0].address!)]
        XCTAssertEqual(merge(twice + [theirs], twice, twice).count, twice.count + 1)
        // Bookmarked again on a phone that lost its list: the one there was.
        let met = merge([Bookmark.site("s13", URL(string: "https://s13.example/")!)], base, base)
        XCTAssertEqual(met, base)
    }

    /// Two different bookmarks under one id, from a file put together by
    /// hand: neither goes.
    func testTwoBookmarksUnderOneIDBothStay() {
        var base = twenty()
        base[1].id = base[0].id
        XCTAssertEqual(names(merge(base + [site("new")], base, base)), (names(base) + ["new"]).sorted())
    }

    // MARK: - kept before any are taken away

    /// The list as it was is kept first, and one that can't be kept is not
    /// taken from: the bookmark goes back up instead.
    func testTheListIsKeptBeforeSyncDeletesFromIt() async {
        for keeps in [true, false] {
            let marks = twenty()
            let (mac, engine, sync) = await agreed(marks)
            mac.keeps = keeps
            sync.arrived("bookmarks", data: json(Array(marks.dropFirst())), at: ahead(5), fields: nil)
            XCTAssertEqual(mac.kept, keeps ? [marks] : [])
            XCTAssertEqual(names(mac.marks), names(keeps ? Array(marks.dropFirst()) : marks))
            XCTAssertEqual(engine.saved, keeps ? [] : ["bookmarks"])
        }
    }

    /// A launch whose file lacks a few of the last list's: taken for
    /// deleted, and that list kept in case they weren't.
    func testALaunchWithAFewMissingKeepsTheListTheyWereIn() async throws {
        let marks = twenty(), mac = FakeMac(), engine = FakeEngine()
        mac.marks = Array(marks.dropFirst(3))
        let sync = try launched(mac, engine, ["bookmarks": marks])
        XCTAssertEqual(mac.kept, [marks])
        XCTAssertEqual(names(mac.marks), names(Array(marks.dropFirst(3))))
        sync.turnOff()
    }

    func testTheKeptFilesAreFiveThePersonsOwnAndReadBack() throws {
        let folder = temporary()
        var marks = twenty()
        marks[0].title = #"Fish & "chips" <b>"#
        marks[0].url = "https://s1.example/?a=1&b=2"
        func keep(_ list: [Bookmark], losing: [Bookmark], _ second: Double) -> Bool {
            KeptBookmarks.keep(list, losing: losing, in: folder, now: Date(timeIntervalSinceReferenceDate: 800_000_000 + second))
        }
        XCTAssertTrue(keep(marks, losing: [marks[0]], 0))
        let file = try XCTUnwrap(KeptBookmarks.files(in: folder).first)
        let back = BookmarksFile.parse(try String(contentsOf: file, encoding: .utf8))
        func bare(_ nodes: [Bookmark]) -> [String] { nodes.flatMap { ["\($0.title) \($0.url ?? "folder")"] + bare($0.children ?? []) } }
        XCTAssertEqual(bare(back), bare(marks), "as Bring Things Over reads it")
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        XCTAssertEqual(try mode(folder), 0o700)
        XCTAssertEqual(try mode(file), 0o600)

        // The next one deleted is in that file already.
        XCTAssertTrue(keep(Array(marks.dropFirst()), losing: [marks[1]], 1))
        XCTAssertEqual(KeptBookmarks.files(in: folder), [file])
        // Six more, each with one no file has: the last five stay.
        for n in 1...6 { XCTAssertTrue(keep(marks + [site("x\(n)")], losing: [site("x\(n)")], 1)) }
        let left = KeptBookmarks.files(in: folder)
        XCTAssertEqual(left.count, 5)
        XCTAssertFalse(left.contains(file))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 5, "and nothing half written")
        // Nowhere to put it.
        let blocked = temporary()
        try Data().write(to: blocked)
        XCTAssertFalse(KeptBookmarks.keep(marks, losing: [marks[0]], in: blocked))
    }

    // MARK: - ended halfway

    /// Lun ended after the list was written and before the ledger was: the
    /// next launch has the new list beside the old ledger, whose place in
    /// iCloud is the old one too. The same record comes again.
    func testEndedBetweenTheListAndTheLedgerEndsTheSame() async throws {
        let marks = twenty(), there = Array(marks.dropFirst(2)) + [site("theirs")]
        let mac = FakeMac(), engine = FakeEngine()
        mac.marks = there
        // iCloud refuses what a launch sends before it has read, as it does
        // a save over a version the sender hasn't seen.
        engine.accepts = false
        engine.cloud = [("bookmarks", json(there), ahead(-600))]
        let sync = try launched(mac, engine, ["bookmarks": marks])
        await until { engine.fetches > 0 }
        XCTAssertEqual(mac.marks, there)
        XCTAssertEqual(upstairs(sync), names(there))
        sync.turnOff()
    }

    // MARK: - several devices, in any order

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Three Macs over one folder standing for iCloud, each adding, deleting
    /// and renaming, offering, sending and fetching whenever: they end with
    /// one list, all that was added in it and none that was deleted, and
    /// then nobody writes any more.
    func testThreeMacsInAnyOrderEndWithOneListAndStop() async throws {
        for seed in 1...25 {
            var dice = Dice(state: UInt64(seed))
            let folder = temporary()
            let macs = (0..<3).map { _ in FakeMac() }
            macs[0].marks = twenty() + (21...60).map { site("s\($0)") }
            let devices = macs.map { device($0, folder) }
            for one in devices {
                one.sync.turnOn()
                await one.sync.join()
                one.engine.flush()
            }
            for one in devices { try await one.engine.fetch() }
            var added = Set(names(macs[0].marks)), deleted = Set<String>()
            for step in 0..<60 {
                let n = Int.random(in: 0..<3, using: &dice), mac = macs[n], one = devices[n]
                switch Int.random(in: 0..<8, using: &dice) {
                case 0, 1:
                    let new = site("n\(step)")
                    added.insert("n\(step)")
                    if Bool.random(using: &dice), let at = mac.marks.firstIndex(where: \.isFolder) {
                        mac.marks[at].children?.append(new)
                    } else {
                        mac.marks.insert(new, at: Int.random(in: 0...mac.marks.count, using: &dice))
                    }
                case 2:
                    guard deleted.count < 10, let at = mac.marks.firstIndex(where: { !$0.isFolder }) else { break }
                    deleted.formUnion(names([mac.marks.remove(at: at)]))
                case 3: mac.marks.swapAt(0, mac.marks.count - 1)
                case 4: one.sync.publish()
                case 5: try await one.engine.fetch()
                default: one.engine.flush()
                }
            }
            var quiet = false
            for _ in 0..<12 where !quiet {
                quiet = true
                for one in devices {
                    try await one.engine.fetch()
                    one.sync.publish()
                    if one.engine.flush().contains(where: { $0.hasPrefix("bookmarks") }) { quiet = false }
                }
            }
            XCTAssertTrue(quiet, "seed \(seed): never settles")
            for mac in macs {
                XCTAssertEqual(mac.marks, macs[0].marks, "seed \(seed)")
                XCTAssertEqual(names(mac.marks), added.subtracting(deleted).sorted(), "seed \(seed)")
            }
            for one in devices { one.sync.turnOff() }
        }
    }
}
