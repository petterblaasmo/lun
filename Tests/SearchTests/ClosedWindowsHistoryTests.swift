import AppKit
import XCTest
@testable import Search

/// The windows closed while others stayed open, past a quit
/// (ClosedWindows.swift): written in the session's format, read back by the
/// next launch, and cleared with what they are part of. "The next launch" is
/// a second list on the same file, which reads it as a launch does.
@MainActor
final class ClosedWindowsHistoryTests: XCTestCase {
    private let files = FileManager.default
    private var made: [Browser] = []
    /// The app's own file, and one of the test's own for what only the list
    /// itself is asked.
    private let file = "closed-windows.json"
    private let own = "closed-windows-test.json"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        sweep()
    }

    override func tearDown() async throws {
        made += Browsers.all.filter { browser in reopened.contains(browser.record.id) && !made.contains { $0 === browser } }
        for browser in made {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.contentView = nil
            window?.close()
        }
        made.removeAll()
        reopened.removeAll()
        sweep()
        try await super.tearDown()
    }

    /// The windows a test had Browsers open again, by their records.
    private var reopened: Set<UUID> = []

    private func sweep() {
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Store.folder.path)
        for profile in Set(Browsers.closed.map(\.profile)) { Browsers.forgetClosed(of: profile, since: .distantPast) }
        for file in (try? files.contentsOfDirectory(atPath: Store.folder.path)) ?? [] where file.hasPrefix("closed-windows") {
            try? files.removeItem(at: Store.file(file))
        }
        // Nothing remembered of one that couldn't be set aside.
        ClosedWindows(file: own).load()
    }

    // MARK: - past a quit

    func testAClosedWindowIsThereAfterARelaunch() throws {
        window()
        let browser = window()
        browser.prefs.usesTabGroups = true
        browser.prefs.splitView = true
        let names = ["one", "two", "three", "four"]
        let tabs = pages(names, in: browser)
        let group = browser.addTabGroup(containing: tabs[0])
        browser.renameTabGroup(group, to: "Trip")
        browser.pair(tabs[2], with: tabs[1], onLeft: false)
        close(browser)
        let closed = try XCTUnwrap(Browsers.closed.last)

        let next = relaunch()
        let back = try XCTUnwrap(next.list.first)
        XCTAssertEqual(next.list.count, 1)
        XCTAssertEqual(try json(back.record), try json(closed.record), "written as it was closed")
        XCTAssertEqual(back.at, closed.at)
        XCTAssertEqual(back.profile, Profile.personalID)

        let again = Browser(record: back.returning(spaces: Spaces.read(profile: back.profile)))
        made.append(again)
        XCTAssertEqual(again.tabs.compactMap(\.address), names.map { url($0) })
        XCTAssertEqual(again.tabGroups.map(\.name), ["Trip"])
        XCTAssertEqual(again.split(for: again.tabs[1])?.tabs, [again.tabs[1].id, again.tabs[2].id])
        XCTAssertEqual(again.active?.address, url("three"), "the page in front, in front again")
        XCTAssertTrue(again.tabs.filter { !again.visibleTabIDs.contains($0.id) }.allSatisfy(\.asleep), "asleep until looked at")
    }

    /// The file as this version writes it: what a later one has to read. Of
    /// a profile with no window open: one whose window has its session files
    /// already leaves the line out (testAProfilesWindowOpenAtLaunchIsItsLastOneBack).
    func testTheFileIsReadAsItIsWritten() throws {
        let space = Space.firstID.uuidString, profile = UUID()
        try write("""
        [{"at":\(Date().timeIntervalSinceReferenceDate - 60),"profile":"\(profile.uuidString)","inFiles":true,
          "record":{"id":"00000000-0000-0000-0000-0000000000C1","frame":"{{40, 40}, {900, 700}}","space":"\(space)","rows":{"\(space)":
            {"tabs":[{"url":"https://mail.example/","title":"Mail","pin":"M","muted":false},
                     {"url":"https://one.example/","title":"One","muted":false}],"active":1,"splits":[]}}}}]
        """)
        let list = ClosedWindows(file: own)
        list.load()
        let window = try XCTUnwrap(list.list.first)
        XCTAssertEqual(window.id.uuidString, "00000000-0000-0000-0000-0000000000C1")
        XCTAssertEqual(window.record.rect, NSRect(x: 40, y: 40, width: 900, height: 700))
        XCTAssertEqual(window.record.rows[space]?.tabs.map(\.url), ["https://mail.example/", "https://one.example/"])
        XCTAssertEqual(window.inFiles, true)
        XCTAssertTrue(window.earlier)
        XCTAssertEqual(window.profile, profile)
        XCTAssertEqual(list.lines(of: profile).map(\.page), [URL(string: "https://one.example/")])
    }

    /// The version before had no such file: nothing is listed, and none is
    /// made until a window is closed.
    func testWithNoFileThereIsNothing() {
        let list = relaunch(own)
        XCTAssertTrue(list.list.isEmpty)
        XCTAssertFalse(list.offers(Profile.personalID))
        XCTAssertFalse(files.fileExists(atPath: Store.file(own).path))
        list.add(closed("a"))
        XCTAssertEqual(pages(relaunch(own)), ["a"])
    }

    /// Before it is read, a menu asks only whether there is one to read.
    func testAMenuDoesNotReadTheFile() {
        ClosedWindows(file: own).add(closed("a"))
        let list = ClosedWindows(file: own)
        XCTAssertTrue(list.offers(Profile.personalID))
        XCTAssertTrue(list.lines(of: Profile.personalID).isEmpty, "not read yet")
        list.load()
        XCTAssertEqual(list.lines(of: Profile.personalID).count, 1)
    }

    // MARK: - damaged

    func testAHalfWrittenFileIsSetAside() throws {
        ClosedWindows(file: own).add(closed("a"))
        let half = try Data(contentsOf: Store.file(own)).dropLast(40)
        try half.write(to: Store.file(own))

        let list = relaunch(own)
        XCTAssertTrue(list.list.isEmpty)
        XCTAssertEqual(try aside(), [Data(half)], "kept beside it")
        list.add(closed("b"))
        XCTAssertEqual(pages(relaunch(own)), ["b"])
        XCTAssertEqual(try aside(), [Data(half)])
    }

    func testAnEmptyFileIsAsGoodAsNone() throws {
        for text in ["", "[]"] {
            try write(text)
            let list = relaunch(own)
            XCTAssertTrue(list.list.isEmpty, text)
            list.add(closed("a"))
            XCTAssertEqual(pages(relaunch(own)), ["a"], text)
        }
        XCTAssertEqual(try aside(), [])
    }

    func testOneThatDoesNotReadLosesNoOther() throws {
        let list = ClosedWindows(file: own)
        for page in ["a", "b", "c"] { list.add(closed(page)) }
        var lines = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Store.file(own))) as? [[String: Any]])
        lines[1]["at"] = "yesterday"
        try JSONSerialization.data(withJSONObject: lines).write(to: Store.file(own))
        let next = relaunch(own)
        XCTAssertEqual(pages(next), ["a", "c"])
        next.add(closed("d"))
        XCTAssertEqual(pages(relaunch(own)), ["a", "c", "d"], "and still, once written again")

        // None of them: that is a file to set aside.
        lines = lines.map { _ in ["at": "yesterday"] }
        try JSONSerialization.data(withJSONObject: lines).write(to: Store.file(own))
        XCTAssertTrue(relaunch(own).list.isEmpty)
        XCTAssertEqual(try aside().count, 1)
    }

    /// Neither read nor set aside, as in a folder that takes no rename: it
    /// is left as it is until a save can put it aside, and neither written
    /// over nor removed before that (Store.mayWrite).
    func testAFileThatCantBeReadIsNotWrittenOver() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        let bad = Data(#"[{"at":1,"#.utf8)
        for cleared in [false, true] {
            try bad.write(to: Store.file(own))
            try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: Store.folder.path)
            let list = relaunch(own)
            list.add(closed("a"))
            let still = try? Data(contentsOf: Store.file(own))
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Store.folder.path)
            XCTAssertEqual(pages(list), ["a"], "this run still has it")
            XCTAssertEqual(still, bad, "written over")

            if cleared { list.forget(of: Profile.personalID, since: .distantPast) } else { list.add(closed("b")) }
            XCTAssertEqual(try aside(), [bad], cleared ? "removed" : "written over")
            XCTAssertEqual(pages(relaunch(own)), cleared ? [] : ["a", "b"])
            for name in try files.contentsOfDirectory(atPath: Store.folder.path) where name.hasPrefix("closed-windows-test.") {
                try files.removeItem(at: Store.file(name))
            }
        }
    }

    // MARK: - what is never written

    /// What was typed into a page can be in its history: with the window
    /// while ⇧⌘T has it, and never on disk.
    func testATabsOwnHistoryIsNeverWritten() throws {
        let list = ClosedWindows(file: own)
        var window = closed("a")
        window.record.rows[Space.firstID.uuidString]?.tabs[0].keepsake = Browser.Keepsake(state: "typed-secret")
        list.add(window)
        XCTAssertNotNil(keepsake(list.list[0]))
        let text = String(decoding: try Data(contentsOf: Store.file(own)), as: UTF8.self)
        XCTAssertFalse(text.contains("typed-secret") || text.contains("keepsake"), text)
        XCTAssertNil(keepsake(try XCTUnwrap(relaunch(own).list.first)))

        // Nor held for more than the newest ten.
        for number in 1...ClosedWindows.whole { list.add(closed("later-\(number)")) }
        XCTAssertNil(keepsake(list.list[0]))
        XCTAssertEqual(pages(list).first, "a", "the window is still there")
    }

    func testPrivateWindowsAndPopupsAreNeverThere() throws {
        window()
        let shy = window(privately: true)
        shy.open(url("secret"), foreground: true)
        close(shy)
        let popup = window(popup: true)
        pages(["popup"], in: popup)
        close(popup)
        XCTAssertTrue(Browsers.closed.isEmpty)
        XCTAssertFalse(files.fileExists(atPath: Store.file(file).path))
    }

    /// With Keep history off, this run's ⇧⌘T still has it, as it has the
    /// tabs closed.
    func testWithHistoryOffAWindowIsNotWritten() {
        let prefs = Shared.prefs
        let kept = prefs.keepsHistory
        defer { prefs.keepsHistory = kept }
        prefs.keepsHistory = false
        window()
        let browser = window()
        pages(["a"], in: browser)
        close(browser)
        XCTAssertEqual(Browsers.closed.count, 1)
        XCTAssertFalse(files.fileExists(atPath: Store.file(file).path))
    }

    /// An empty window comes back with ⇧⌘T as before, and is no line in
    /// History nor in the file.
    func testAnEmptyWindowIsNotWritten() {
        window()
        close(window())
        XCTAssertEqual(Browsers.closed.count, 1)
        XCTAssertTrue(ClosedWindows.shared.lines(of: Profile.personalID).isEmpty)
        XCTAssertFalse(files.fileExists(atPath: Store.file(file).path))
    }

    // MARK: - how many, how long

    func testTheNewestTwentyFiveAreKept() {
        let list = ClosedWindows(file: own)
        for number in 1...30 { list.add(closed("\(number)")) }
        // Empty ones take no other's place.
        for _ in 1...3 { list.add(closed(nil)) }
        XCTAssertEqual(pages(list), (6...30).map(String.init))
        XCTAssertEqual(pages(relaunch(own)), (6...30).map(String.init))
    }

    func testAWindowGoesAfterAMonth() {
        let now = Date()
        let list = ClosedWindows(file: own)
        list.add(closed("old", at: now.addingTimeInterval(-29 * 86_400)))
        list.add(closed("new", at: now))
        XCTAssertEqual(pages(relaunch(own)), ["old", "new"])

        let later = now.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(list.lines(of: Profile.personalID, now: later).count, 1, "nor listed, before anything else is closed")
        XCTAssertNil(list.newest(for: Profile.personalID, now: now.addingTimeInterval(31 * 86_400)))
        XCTAssertEqual(ClosedWindows.trimmed(list.list, now: later).count, 1)
    }

    func testAnAgedWindowLeavesTheFileAtTheNextLaunch() throws {
        try JSONEncoder().encode([closed("old", at: Date().addingTimeInterval(-31 * 86_400)), closed("new")])
            .write(to: Store.file(own))
        XCTAssertEqual(pages(relaunch(own)), ["new"])
        XCTAssertFalse(String(decoding: try Data(contentsOf: Store.file(own)), as: UTF8.self).contains("/old"))
    }

    // MARK: - cleared

    func testClearingHistoryClearsTheFileAtOnce() {
        let browser = window()
        closeWindow(with: ["a"])
        closeWindow(with: ["b"])
        XCTAssertEqual(pages(relaunch()), ["a", "b"])
        browser.clearHistory()
        XCTAssertFalse(files.fileExists(atPath: Store.file(file).path))
    }

    func testClearingARangeKeepsWhatWasClosedBefore() {
        let browser = window()
        closeWindow(with: ["a"])
        Thread.sleep(forTimeInterval: 0.02)
        let cutoff = Date()
        Thread.sleep(forTimeInterval: 0.02)
        closeWindow(with: ["b"])
        browser.clearHistory(range: .lastHour, now: cutoff.addingTimeInterval(3_600))
        XCTAssertEqual(pages(relaunch()), ["a"])
    }

    func testClearingOneSpaceTakesOnlyItsTabs() {
        Shared.prefs.usesSpaces = true
        let apart = space("Apart")
        let browser = window()
        closeWindow(with: ["a"], and: ["secret"], in: apart)
        closeWindow(with: [], and: ["secret"], in: apart)
        browser.clearHistory(in: apart)
        XCTAssertEqual(pages(relaunch()), ["a"])
    }

    func testADeletedSpacesTabsGo() throws {
        Shared.prefs.usesSpaces = true
        let apart = space("Apart")
        let browser = window()
        closeWindow(with: ["a"], and: ["b"], in: apart)
        closeWindow(with: [], and: ["b"], in: apart)
        browser.deleteSpace(apart)
        let list = relaunch()
        XCTAssertEqual(pages(list), ["a"])
        // It closed on the space that is gone: another of its profile's.
        let back = try XCTUnwrap(list.list.first)
        XCTAssertEqual(back.record.space, apart)
        XCTAssertEqual(back.returning(spaces: Spaces.read(profile: back.profile)).space, Space.firstID)
    }

    func testADeletedProfilesWindowsGo() {
        let work = Profiles.shared.add(named: "Work")
        window()
        closeWindow(with: ["a"])
        closeWindow(with: ["work"], from: work.home)
        XCTAssertEqual(pages(relaunch()), ["a", "work"])
        Profiles.shared.delete(work.id)
        XCTAssertEqual(pages(relaunch()), ["a"])
    }

    // MARK: - whose, and in what order

    func testEachProfileSeesItsOwn() {
        let work = UUID()
        let list = ClosedWindows(file: own)
        list.add(closed("a"))
        list.add(closed("b", of: work))
        XCTAssertEqual(list.lines(of: Profile.personalID).map(\.page), [url("a")])
        XCTAssertEqual(list.lines(of: work).map(\.page), [url("b")])
        XCTAssertEqual(list.newest(for: Profile.personalID)?.profile, work, "closed just now, ⇧⌘T still takes it from any window")

        let next = relaunch(own)
        XCTAssertEqual(next.lines(of: Profile.personalID).map(\.page), [url("a")])
        XCTAssertEqual(next.newest(for: Profile.personalID)?.profile, Profile.personalID, "after a relaunch, only its own")
        XCTAssertEqual(next.newest(for: work)?.profile, work)
        XCTAssertNil(next.newest(for: UUID()))
        XCTAssertFalse(next.offers(UUID()))
    }

    func testALineSaysHowManyTabsAndWhen() {
        let now = Date()
        let list = ClosedWindows(file: own)
        var window = closed("a", at: now)
        window.record.rows[Space.firstID.uuidString]?.tabs.insert(.init(url: "https://mail.example/", title: "Mail", pin: "M"), at: 0)
        window.record.rows[Space.firstID.uuidString]?.active = 1
        list.add(window)
        list.add(closed("b", "c", at: now))
        XCTAssertEqual(list.lines(of: Profile.personalID, now: now).map(\.title),
                       ["Window with 2 Tabs, Today \(When.clock(now))", "Window with 1 Tab, Today \(When.clock(now))"])
        XCTAssertEqual(list.lines(of: Profile.personalID, now: now).map(\.page), [url("b"), url("a")])
        XCTAssertEqual(list.lines(of: Profile.personalID, now: now.addingTimeInterval(86_400)).first?.title,
                       "Window with 2 Tabs, Yesterday \(When.clock(now))", "said anew the next day")
    }

    /// ⇧⌘T goes by when each thing was closed, windows and tabs together,
    /// and History has them in the same order.
    func testTabsAndWindowsComeBackInOrder() throws {
        let browser = window()
        let tabs = pages(["a", "b", "c"], in: browser)
        browser.close(tabs[1])
        Thread.sleep(forTimeInterval: 0.02)
        closeWindow(with: ["w"])
        Thread.sleep(forTimeInterval: 0.02)
        browser.close(tabs[2])
        let lines = browser.closedLines.map { line -> URL? in
            switch line {
            case .tab(let ghost): return ghost.url
            case .window(let window): return window.page
            }
        }
        XCTAssertEqual(lines, [url("c"), url("w"), url("b")])

        XCTAssertEqual(browser.reopenTitle, "Reopen Closed Tab")
        browser.reopen()
        XCTAssertEqual(browser.ghosts.count, 1)
        XCTAssertEqual(browser.reopenTitle, "Reopen Closed Window")
        let count = Browsers.all.count
        reopened = Set(Browsers.closed.map(\.id))
        browser.reopen()
        XCTAssertEqual(Browsers.all.count, count + 1)
        XCTAssertEqual(Browsers.all.last?.tabs.map(\.address), [url("w")])
        XCTAssertTrue(Browsers.closed.isEmpty)
        XCTAssertFalse(files.fileExists(atPath: Store.file(file).path), "open, so no longer closed on disk")
        XCTAssertEqual(browser.reopenTitle, "Reopen Closed Tab")
        browser.reopen()
        XCTAssertEqual(browser.tabs.map(\.address), [url("a"), url("b"), url("c")])
        XCTAssertFalse(browser.hasClosed)
    }

    /// One picked in History, not the newest.
    func testOnePickedComesBackAndTheOthersStay() {
        window()
        closeWindow(with: ["a"])
        closeWindow(with: ["b"])
        let first = Browsers.closed[0].id
        reopened = [first]
        XCTAssertTrue(Browsers.reopenWindow(first))
        XCTAssertEqual(Browsers.all.last?.tabs.map(\.address), [url("a")])
        XCTAssertEqual(pages(relaunch()), ["b"])
        XCTAssertFalse(Browsers.reopenWindow(first), "once")
    }

    /// Windows that were one (OneWindow.swift) come out together, the one
    /// asked for first; apart, each is its own.
    func testWindowsMergedInOneComeBackTogether() {
        let merge = UUID()
        let list = ClosedWindows(file: own)
        func fill() {
            list.forget(of: Profile.personalID, since: .distantPast)
            list.add(closed("before"))
            for page in ["tucked", "head"] {
                var window = closed(page)
                window.record.merge = merge
                list.add(window)
            }
            list.add(closed("after"))
        }
        fill()
        let tucked = list.list[1].id
        XCTAssertEqual(list.remove(tucked, merged: true).map { page($0) }, ["tucked", "head"])
        XCTAssertEqual(pages(list), ["before", "after"])
        XCTAssertEqual(pages(relaunch(own)), ["before", "tucked", "head", "after"], "still in the file until they are written as open")
        fill()
        XCTAssertEqual(list.remove(nil, merged: true).map { page($0) }, ["after"])
        XCTAssertEqual(list.remove(nil, merged: true).map { page($0) }, ["head", "tucked"])
        fill()
        _ = list.remove(nil, merged: false)
        XCTAssertEqual(list.remove(nil, merged: false).map { page($0) }, ["head"])
        XCTAssertEqual(pages(list), ["before", "tucked"])
    }

    // MARK: - open or closed, never both

    /// The last window closed, then quit: kept as it is, it comes back open.
    func testTheLastWindowClosedIsNotOneOfThem() throws {
        let browser = window()
        pages(["a"], in: browser)
        let others = Browsers.all.filter { $0 !== browser && $0.isOpen && !$0.isPopup && !$0.isPrivate }
        for other in others { other.shut = true }
        defer { for other in others { other.shut = false } }
        Browsers.closing(try XCTUnwrap(browser.window))
        XCTAssertTrue(browser.shut)
        XCTAssertTrue(Browsers.closed.isEmpty)
    }

    func testWindowsOpenAtAQuitAreNotClosed() throws {
        window()
        let browser = window()
        pages(["a"], in: browser)
        Browsers.quitting = true
        defer { Browsers.quitting = false }
        Browsers.closing(try XCTUnwrap(browser.window))
        XCTAssertTrue(Browsers.closed.isEmpty)
        XCTAssertTrue(Browsers.all.contains { $0 === browser })
    }

    /// A crash between the two files leaves a window in both.
    func testAWindowInBothFilesIsOpen() throws {
        let browser = window()
        var both = closed("a")
        both.record.id = browser.record.id
        try JSONEncoder().encode([both, closed("b")]).write(to: Store.file(own))
        XCTAssertEqual(pages(relaunch(own)), ["b"])
        XCTAssertEqual(pages(relaunch(own)), ["b"])
    }

    /// The last window of a profile closed beside another's: its tabs stay in
    /// the profile's files, and its next window opens with them. That is the
    /// closed one back, not a second copy of it.
    func testAProfilesNextWindowIsItsLastOneBack() {
        let work = Profiles.shared.add(named: "Work")
        defer { Profiles.shared.delete(work.id) }
        window()
        closeWindow(with: ["work"], from: work.home)
        XCTAssertEqual(Browsers.closed.map(\.inFiles), [true])
        XCTAssertEqual(pages(relaunch()), ["work"])

        let next = window(in: work.home)
        XCTAssertEqual(next.tabs.map(\.address), [url("work")])
        XCTAssertTrue(Browsers.closed.isEmpty)
        XCTAssertFalse(files.fileExists(atPath: Store.file(file).path))
    }

    /// The same after a relaunch, when that window is there before the file
    /// is read.
    func testAProfilesWindowOpenAtLaunchIsItsLastOneBack() throws {
        let work = Profiles.shared.add(named: "Work")
        defer { Profiles.shared.delete(work.id) }
        window(in: work.home)
        var last = closed("work", of: work.id)
        last.inFiles = true
        for (fresh, left) in [(false, [String]()), (true, ["work"])] {
            try JSONEncoder().encode([last]).write(to: Store.file(own))
            let list = ClosedWindows(file: own)
            list.load(fresh: fresh)
            XCTAssertEqual(pages(list), left)
        }
    }

    /// With Start with a fresh window the files were cut down at launch, so
    /// what the closed one had is only in its own line.
    func testAFreshStartKeepsTheClosedOnesTabs() throws {
        var last = closed("a", of: UUID())
        last.inFiles = true
        try JSONEncoder().encode([last]).write(to: Store.file(own))
        let list = ClosedWindows(file: own)
        list.load(fresh: true)
        XCTAssertEqual(pages(list), ["a"])
        XCTAssertNil(list.list[0].inFiles)
        XCTAssertNil(relaunch(own).list[0].inFiles, "written down, for a launch after it")
    }

    /// Another of the profile's closed windows opened first has its rows
    /// written over the last one's: that one's tabs are only in the list.
    func testAnotherOfTheProfilesWindowsBackLeavesTheLastOneListed() throws {
        let work = Profiles.shared.add(named: "Work")
        defer { Profiles.shared.delete(work.id) }
        window()
        let stays = window(in: work.home)
        closeWindow(with: ["first"], from: work.home)
        pages(["last"], in: stays)
        close(stays)
        XCTAssertEqual(Browsers.closed.map(\.inFiles), [nil, true])

        let first = Browsers.closed[0].id
        reopened = [first]
        XCTAssertTrue(Browsers.reopenWindow(first))
        XCTAssertEqual(pages(ClosedWindows.shared), ["last"])
        XCTAssertNil(Browsers.closed[0].inFiles)
        XCTAssertEqual(Session.read(space: work.home).tabs.map(\.url), [url("first").absoluteString])
    }

    /// Tabs that close themselves count from the last look: the days a
    /// window lay closed are not among them (Closing.swift).
    func testTheTimeClosedDoesNotCountAsTimeLeftAlone() throws {
        let now = Date()
        let at = now.addingTimeInterval(-3 * 86_400)
        var window = closed("a", at: at)
        let space = Space.firstID.uuidString
        window.record.rows[space]?.tabs[0].touched = at.addingTimeInterval(-60)
        window.record.rows[space]?.tabs[0].letGo = at.addingTimeInterval(-30)
        let back = window.returning(now: now, spaces: [Space.first()])
        let entry = try XCTUnwrap(back.rows[space]?.tabs.first)
        XCTAssertEqual(try XCTUnwrap(entry.touched).timeIntervalSince(now), -60, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(entry.letGo).timeIntervalSince(now), -30, accuracy: 0.01)
    }

    // MARK: - the pieces

    private func url(_ name: String) -> URL { URL(string: "https://example.com/\(name)")! }

    /// The list as the next launch has it.
    private func relaunch(_ name: String = "closed-windows.json") -> ClosedWindows {
        let list = ClosedWindows(file: name)
        list.load(fresh: false)
        return list
    }

    /// A closed window with these pages, one tab each; nil for an empty one.
    private func closed(_ names: String?..., at: Date = Date(), of profile: UUID = Profile.personalID) -> ClosedWindow {
        var record = WindowRecord()
        let tabs = names.compactMap { $0 }.map { Session.Entry(url: url($0).absoluteString, title: $0) }
        record.rows[Space.firstID.uuidString] = Session.Shape(tabs: tabs, active: 0)
        return ClosedWindow(record: record, at: at, profile: profile)
    }

    /// The first page of a closed window that isn't a pin.
    private func page(_ window: ClosedWindow) -> String {
        window.record.rows.values.flatMap(\.tabs).first { $0.pin == nil }
            .flatMap { URL(string: $0.url)?.lastPathComponent } ?? ""
    }

    private func pages(_ list: ClosedWindows) -> [String] { list.list.filter(\.holds).map { page($0) } }

    private func keepsake(_ window: ClosedWindow) -> Browser.Keepsake? {
        window.record.rows[Space.firstID.uuidString]?.tabs.first?.keepsake
    }

    private func json(_ record: WindowRecord) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(record), as: UTF8.self)
    }

    private func write(_ text: String) throws {
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: Store.file(own))
    }

    /// What was set aside from the test's own file.
    private func aside() throws -> [Data] {
        try files.contentsOfDirectory(atPath: Store.folder.path).filter { $0.hasPrefix("closed-windows-test.unreadable-") }
            .map { try Data(contentsOf: Store.file($0)) }
    }

    private func space(_ name: String) -> UUID {
        let space = Space(id: UUID(), name: name, colour: 1, sharesSignIns: false)
        Spaces.write(Spaces.read() + [space])
        return space.id
    }

    /// A browser with a window of its own far off every screen, never
    /// ordered in, known to Browsers as a window made by Browsers.open is.
    @discardableResult
    private func window(in space: UUID = Space.firstID, privately: Bool = false, popup: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(space: space), websitePopup: popup, privately: privately)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        browser.window = window
        Browsers.register(browser)
        made.append(browser)
        return browser
    }

    /// The space on screen's row, these pages alone, asleep.
    @discardableResult
    private func pages(_ names: [String], in browser: Browser) -> [Tab] {
        let tabs = names.map { name in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: url(name), title: name)
            return tab
        }
        browser.showRow(tabs, active: tabs[0].id)
        return tabs
    }

    private func close(_ browser: Browser) {
        if let window = browser.window { Browsers.closing(window) }
    }

    /// A window of `home`'s with these pages, and `others` in another of its
    /// spaces, closed while others stay open.
    private func closeWindow(with names: [String], from home: UUID = Space.firstID, and others: [String] = [], in other: UUID? = nil) {
        let browser = window(in: home)
        if !names.isEmpty { pages(names, in: browser) }
        if let other {
            browser.enter(other)
            pages(others, in: browser)
        }
        close(browser)
    }
}
