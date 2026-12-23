import Foundation
import XCTest
@testable import Search

/// Bookmarks and a list that is old, short, or cut into several records
/// (#1743). The bookmarks are one record, and the latest one wins whole: a
/// device that lost its list, or never read the newest, stamps what it has
/// now and takes the rest away everywhere. Here a Mac and its iCloud agree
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
    private func launched(_ mac: FakeMac, _ engine: FakeEngine, _ values: [String: [Bookmark]]) throws -> ICloudSync {
        var saved = ICloudLedger()
        saved.joined = true
        saved.folders = true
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
}
