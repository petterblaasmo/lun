import Foundation
import XCTest
@testable import Search

/// A save the disk doesn't take (Disk): the old file stays as it was with
/// nothing half-written beside it, the save is tried again until it lands or
/// a newer one takes its place, what is read meanwhile is what was saved, and
/// the windows say so once a try again has failed too. The disk here is a
/// folder nothing can be written to, a folder where the file should be, or a
/// limit on how big a file may get; on a real disk with no room left it is
/// Tests/disk_full.py.
final class DiskFailureTests: XCTestCase {
    private var folder: URL!
    private var asked: Set<URL> = []
    private let files = FileManager.default

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUpWithError() throws {
        folder = files.temporaryDirectory.appendingPathComponent("disk-failure-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        Disk.drain()
        XCTAssertNil(Disk.trouble)
    }

    override func tearDown() {
        reopen(folder)
        reopen(Store.folder)
        asked.forEach { Disk.remove($0, now: true) }
        Disk.pace = 1
        Disk.drain()
        XCTAssertNil(Disk.trouble, "Nothing is left waiting for the next test")
        try? files.removeItem(at: folder)
    }

    /// No room: nothing can be made in it.
    private func shut(_ folder: URL) { try? files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path) }
    private func reopen(_ folder: URL) { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

    /// A file of this test's, with yesterday's save in it.
    private func file(_ name: String, holding text: String? = "yesterday") throws -> URL {
        let file = folder.appendingPathComponent(name)
        asked.insert(file)
        if let text { try Data(text.utf8).write(to: file) }
        return file
    }

    private func text(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }
    private func names() throws -> [String] { try files.contentsOfDirectory(atPath: folder.path).sorted() }

    private func eventually(_ why: String, within seconds: TimeInterval = 20, line: UInt = #line, _ holds: () -> Bool) {
        let limit = Date().addingTimeInterval(seconds)
        while !holds() {
            guard Date() < limit else { return XCTFail(why, line: line) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.lock(); value += 1; lock.unlock() }
        var now: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    // MARK: - what is on disk after one failed

    func testAFailedSaveLeavesTheOldFileAsItWas() throws {
        for (now, brisk) in [(false, false), (false, true), (true, false), (true, true)] {
            let file = try file("row-\(now)-\(brisk).json")
            let before = try names()
            shut(folder)
            Disk.write(file, now: now, brisk: brisk) { Data("today".utf8) }
            Disk.settle(file)
            XCTAssertEqual(text(file), "yesterday")
            XCTAssertEqual(try names(), before)
            reopen(folder)
        }
    }

    /// Everything written but the name not to be had: a folder with that
    /// name, which no file takes the place of.
    func testASaveThatCantTakeItsPlaceLeavesNothingBesideIt() throws {
        let file = try file("row.json", holding: nil)
        try files.createDirectory(at: file.appendingPathComponent("kept"), withIntermediateDirectories: true)
        for brisk in [false, true] {
            Disk.write(file, brisk: brisk) { Data("today".utf8) }
            Disk.settle(file)
            XCTAssertEqual(try names(), ["row.json"])
        }
        XCTAssertTrue(files.fileExists(atPath: file.appendingPathComponent("kept").path))
    }

    /// Part of it written and then no more, as on a disk that fills up: a
    /// process may be told how big a file it may write.
    func testAHalfWrittenSaveIsTakenAway() throws {
        let file = try file("row.json")
        signal(SIGXFSZ, SIG_IGN)
        defer { signal(SIGXFSZ, SIG_DFL) }
        var old = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &old), 0)
        for brisk in [false, true] {
            var small = rlimit(rlim_cur: 1 << 20, rlim_max: old.rlim_max)
            XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &small), 0)
            Disk.write(file, brisk: brisk) { Data(repeating: 97, count: 3 << 20) }
            Disk.settle(file)
            XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &old), 0)
            XCTAssertEqual(text(file), "yesterday")
            XCTAssertEqual(try names(), ["row.json"], "The megabyte there was room for is gone again")
        }
        Disk.drain()
        XCTAssertEqual(try Data(contentsOf: file).count, 3 << 20, "And with room it lands whole")
    }

    // MARK: - tried again

    func testAFailedSaveLandsOnceThereIsRoom() throws {
        Disk.pace = 0.02
        for (now, brisk) in [(false, false), (false, true), (true, false)] {
            let file = try file("row-\(now)-\(brisk).json")
            shut(folder)
            Disk.write(file, now: now, brisk: brisk) { Data("today".utf8) }
            Disk.settle(file)
            XCTAssertEqual(text(file), "yesterday")
            reopen(folder)
            eventually("Saved with nobody asking again") { self.text(file) == "today" }
        }
        XCTAssertFalse(try names().contains { $0.hasSuffix(".writing") })
    }

    func testASaveOvertakenWhileItWaitsIsNotTriedAgain() throws {
        let file = try file("row.json")
        let older = Count(), newer = Count()
        shut(folder)
        Disk.write(file) { older.add(); return Data("older".utf8) }
        Disk.settle(file)
        Disk.write(file) { newer.add(); return Data("newer".utf8) }
        Disk.settle(file)
        XCTAssertEqual([older.now, newer.now], [1, 1])
        reopen(folder)
        Disk.drain()
        XCTAssertEqual(text(file), "newer")
        XCTAssertEqual([older.now, newer.now], [1, 2], "Only the newest is tried again")
    }

    /// Room again shows on the first save that lands: what else waits is
    /// tried then, not when its own time comes.
    func testTheRestLandWhenOneDoes() throws {
        let small = try file("session.json"), large = try file("history.json")
        shut(folder)
        Disk.write(small, brisk: true) { Data("tabs".utf8) }
        Disk.write(large) { Data("places".utf8) }
        Disk.settle(small)
        Disk.settle(large)
        reopen(folder)
        let since = Date()
        Disk.write(small, brisk: true) { Data("tabs, later".utf8) }
        eventually("The other with it") { self.text(large) == "places" }
        XCTAssertLessThan(Date().timeIntervalSince(since), CookieWriteRetries.first - 1, "sooner than its own next try")
        XCTAssertEqual(text(small), "tabs, later")
    }

    /// Quitting tries what waits once more, and doesn't stay for it.
    func testQuittingTriesOnceMore() throws {
        let file = try file("row.json")
        shut(folder)
        Disk.write(file) { Data("today".utf8) }
        Disk.settle(file)
        Disk.drain()
        XCTAssertEqual(text(file), "yesterday")
        reopen(folder)
        Disk.drain()
        XCTAssertEqual(text(file), "today")
    }

    /// Before a quit: what failed is tried once more, and only what fails
    /// again is something to ask about.
    func testWhatIsUnsavedIsAskedAfterOneMoreTry() throws {
        XCTAssertNil(Disk.unsaved())
        let file = try file("row.json")
        shut(folder)
        Disk.write(file) { Data("today".utf8) }
        Disk.settle(file)
        XCTAssertNil(Disk.trouble, "not said yet, and lost all the same")
        XCTAssertEqual(Disk.unsaved(), .other)
        reopen(folder)
        XCTAssertNil(Disk.unsaved())
        XCTAssertEqual(text(file), "today")
    }

    func testAFileRemovedWhileItsSaveWaitsStaysGone() throws {
        Disk.pace = 0.01
        let file = try file("row.json")
        shut(folder)
        Disk.write(file) { Data("today".utf8) }
        eventually("The try again fails too") { Disk.trouble != nil }
        reopen(folder)
        // Whether or not a try got in between.
        Disk.remove(file, now: true)
        XCTAssertNil(Disk.trouble, "Nothing left to save")
        XCTAssertNil(Disk.contents(of: file))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(files.fileExists(atPath: file.path))
    }

    /// iCloud's ledger says which bookmarks were read, and one beside a
    /// bookmarks file from before them would send their deletion at the next
    /// launch: it isn't written until the lists it speaks of are, not even
    /// on the way out, when it would fit and they don't.
    func testTheLedgerWaitsForTheListsItSpeaksOf() throws {
        let lists = folder.appendingPathComponent("lists")
        try files.createDirectory(at: lists, withIntermediateDirectories: true)
        let list = lists.appendingPathComponent("bookmarks.json")
        asked.insert(list)
        try Data("yesterday".utf8).write(to: list)
        let ledger = try file("icloud.json")
        shut(lists)
        Disk.write(list) { Data("today".utf8) }
        Disk.write(ledger, behind: true) { Data("read today's".utf8) }
        Disk.settle(ledger)
        XCTAssertEqual(text(ledger), "yesterday")
        XCTAssertEqual(Disk.contents(of: ledger), Data("read today's".utf8), "This run knows what it said")
        Disk.drain()
        Disk.write(ledger, now: true, behind: true) { Data("read today's, quitting".utf8) }
        XCTAssertEqual(text(ledger), "yesterday")
        reopen(lists)
        Disk.write(list) { Data("this evening".utf8) }
        eventually("Right after the list") { self.text(ledger) == "read today's, quitting" }
        XCTAssertEqual(text(list), "this evening")
        // And with nothing in its way, as any other.
        Disk.write(ledger, behind: true) { Data("later".utf8) }
        Disk.settle(ledger)
        XCTAssertEqual(text(ledger), "later")
    }

    // MARK: - read as saved

    func testAReadFindsTheSaveThatWaits() throws {
        let new = try file("new.json", holding: nil)
        let file = try file("row.json")
        shut(folder)
        Disk.write(file) { Data("today".utf8) }
        Disk.write(new) { Data("first".utf8) }
        XCTAssertEqual(Disk.contents(of: file), Data("today".utf8))
        XCTAssertEqual(Store.read(file) { String(decoding: $0, as: UTF8.self) }, "today")
        XCTAssertEqual(Store.read(new) { String(decoding: $0, as: UTF8.self) }, "first", "Though there is no file at all")
        XCTAssertEqual(text(file), "yesterday")
        reopen(folder)
        Disk.drain()
        XCTAssertEqual(text(file), "today")
        XCTAssertEqual(Disk.contents(of: file), Data("today".utf8))
    }

    /// A space left on a full disk and gone back to: its row is read from its
    /// file, which has the tabs from when there was last room.
    func testASpaceGoneBackToHasTheTabsItWasLeftWith() throws {
        let space = UUID()
        asked.insert(Store.file("session-\(space.uuidString).json"))
        func row(_ name: String) -> Session.Shape {
            Session.Shape(tabs: [Session.Entry(url: "https://\(name).example/", title: name)], active: 0)
        }
        Session.write(now: true, space: space, row("yesterday"))
        shut(Store.folder)
        Session.write(space: space, row("today"))
        XCTAssertEqual(Session.read(space: space).tabs.map(\.title), ["today"])
        reopen(Store.folder)
        Disk.drain()
        XCTAssertEqual(Session.read(space: space).tabs.map(\.title), ["today"])
    }

    // MARK: - said

    /// Not async: the main queue, which tells the windows, runs while this
    /// one waits.
    @MainActor
    func testItIsSaidAfterTheSecondFailureAndNoLongerThanItIsTrue() throws {
        Disk.pace = 0.4
        let file = try file("row.json")
        shut(folder)
        for n in 0..<5 {
            Disk.write(file, brisk: true) { Data("save \(n)".utf8) }
            Disk.settle(file)
        }
        XCTAssertNil(Disk.trouble, "Five saves in a moment are one hiccup")
        Disk.pace = 0.01
        eventually("Tried again, and failed again") { Disk.trouble == .other }
        eventually("The windows hear of it") { SavingTrouble.shared.trouble == .other }
        reopen(folder)
        eventually("A save got through") { Disk.trouble == nil && SavingTrouble.shared.trouble == nil }
        XCTAssertEqual(text(file), "save 4")
    }

    func testOnlyAFullDiskIsCalledFull() {
        XCTAssertEqual(Disk.Trouble(ENOSPC), .full)
        XCTAssertEqual(Disk.Trouble(EDQUOT), .full)
        XCTAssertEqual(Disk.Trouble(EACCES), .other)
        XCTAssertEqual(Disk.Trouble(EROFS), .other)
    }

    // MARK: - the next launch

    /// Yesterday's file, one cut off in the middle and an empty one, each with
    /// a save beside it that never finished: read as they were before there
    /// were tries again, and saved over.
    func testWhatACrashLeavesDoesNoHarm() throws {
        let whole = #"[{"url":"https://a.example/"}]"#
        for (name, held, reads) in [("whole", whole, true), ("cut", String(whole.prefix(12)), false), ("empty", "", false)] {
            let file = try file("\(name).json", holding: held)
            let beside = folder.appendingPathComponent(".\(name).json.9999999.writing")
            try Data(#"[{"url":"https"#.utf8).write(to: beside)
            let read = Store.read(file) { try? JSONDecoder().decode([[String: String]].self, from: $0) }
            XCTAssertEqual(read != nil, reads, name)
            Disk.write(file, brisk: true) { Data(whole.utf8) }
            Disk.settle(file)
            XCTAssertEqual(text(file), whole, name)
            try files.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: beside.path)
        }
        XCTAssertEqual(try names().filter { $0.hasPrefix("cut.unreadable-") }.count, 1, "Set aside as before; the empty one had nothing to keep")
        Disk.clearLeftovers(in: folder)
        XCTAssertFalse(try names().contains { $0.hasSuffix(".writing") })
    }

    func testOnlyLunsOwnOldLeftoversGo() throws {
        let old = Date().addingTimeInterval(-120)
        func make(_ name: String, _ date: Date) throws {
            let file = folder.appendingPathComponent(name)
            try Data("half".utf8).write(to: file)
            try files.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try make(".history.json.812.writing", old)
        try make(".history.json.813.writing", Date())
        // The session cookies' own, which they clear themselves, and what
        // only looks like one.
        for name in [".session-cookies-default.json.\(UUID().uuidString).writing", ".writing", ".7.writing",
                     "history.json.7.writing", ".history.json.7.writing.txt", "history.json"] { try make(name, old) }
        let folderCalled = folder.appendingPathComponent(".mine.1.writing")
        try files.createDirectory(at: folderCalled, withIntermediateDirectories: true)
        try files.setAttributes([.modificationDate: old], ofItemAtPath: folderCalled.path)
        let before = Set(try names())
        Disk.clearLeftovers(in: folder)
        XCTAssertEqual(before.subtracting(try names()), [".history.json.812.writing"])
        Disk.clearLeftovers(in: folder.appendingPathComponent("not there"))
    }
}
