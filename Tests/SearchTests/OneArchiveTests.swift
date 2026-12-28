import AppKit
import Combine
import XCTest
@testable import Search

/// One Archive: the tabs you close, the ones Lun closes and the groups you
/// put away in one list. What goes in it, what never does, how much of each
/// kind it keeps, what takes a line out again, and that 0.6.14's file and
/// this one's read each other.
@MainActor
final class OneArchiveTests: XCTestCase {
    private var made: [Browser] = []
    private var files: [String] = []
    private var kept: (spaces: Bool, groups: Bool, history: Bool, split: Bool, window: Bool, front: Bool)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        kept = (prefs.usesSpaces, prefs.usesTabGroups, prefs.keepsHistory, prefs.splitView, prefs.closesWindowWithLast, prefs.clearKeepsFront)
        prefs.usesSpaces = true
        prefs.usesTabGroups = true
        prefs.keepsHistory = true
        prefs.splitView = false
        prefs.closesWindowWithLast = false
        prefs.clearKeepsFront = false
        for profile in Set(Browsers.closed.map(\.profile)) { Browsers.forgetClosed(of: profile, since: .distantPast) }
        Archive.of(Profile.personalID).clear()
    }

    override func tearDown() async throws {
        Ask.testing = nil
        Ask.asked = []
        for profile in Set(made.map(\.profileID)) { made.first { $0.profileID == profile }?.clearHistory() }
        for browser in made {
            for group in PutAwayGroups.shared.kept(in: browser.spaceID) { _ = PutAwayGroups.shared.take(group.id) }
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.contentView = nil
            window?.close()
        }
        made.removeAll()
        Archive.of(Profile.personalID).clear()
        for name in files { try? FileManager.default.removeItem(at: Store.file(name)) }
        files.removeAll()
        if let kept {
            let prefs = Shared.prefs
            (prefs.usesSpaces, prefs.usesTabGroups, prefs.keepsHistory) = (kept.spaces, kept.groups, kept.history)
            (prefs.splitView, prefs.closesWindowWithLast, prefs.clearKeepsFront) = (kept.split, kept.window, kept.front)
        }
        try await super.tearDown()
    }

    // MARK: - the file

    /// An entry as 0.6.14 has it: all it writes, and all it looks for.
    private struct Old: Codable {
        var id = UUID()
        let url: URL
        let title: String
        let closed: Date
    }

    func testAFileFrom0614ReadsAsItIsAndAllOfItWasLuns() throws {
        let name = file()
        let at = ISO8601DateFormatter()
        let first = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 3_600).rounded())
        try Data("""
        [{"closed":"\(at.string(from: first))","id":"5C000000-0000-4000-8000-0000000000E1","title":"One","url":"https:\\/\\/one.example\\/page"},\
        {"closed":"\(at.string(from: first.addingTimeInterval(-86_400)))","id":"5C000000-0000-4000-8000-0000000000E2","title":"","url":"https:\\/\\/two.example\\/"}]
        """.utf8).write(to: Store.file(name))

        let archive = Archive(file: name)

        XCTAssertEqual(archive.tabs.map(\.id.uuidString), ["5C000000-0000-4000-8000-0000000000E1", "5C000000-0000-4000-8000-0000000000E2"])
        XCTAssertEqual(archive.tabs.map(\.url.absoluteString), ["https://one.example/page", "https://two.example/"])
        XCTAssertEqual(archive.tabs.map(\.title), ["One", ""])
        XCTAssertEqual(archive.tabs.first?.closed, first)
        XCTAssertEqual(archive.tabs.map(\.closer), [.lun, .lun], "nothing said is closed by Lun, as all of it was")
        XCTAssertEqual(archive.tabs.map(\.space), [nil, nil])
    }

    func testAFullFileFrom0614IsReadWhole() throws {
        let name = file()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let now = Date()
        try encoder.encode((0..<Archive.cap).map { Old(url: url("p\($0)"), title: "\($0)", closed: now.addingTimeInterval(-Double($0) * 60)) })
            .write(to: Store.file(name))
        XCTAssertEqual(Archive(file: name).tabs.count, Archive.cap)
    }

    func test0614ReadsAFileWrittenByThis() throws {
        let name = file(), archive = Archive(file: name)
        archive.add(url("lun"), title: "Lun closed it", at: Date().addingTimeInterval(-60), by: .lun)
        archive.add(url("you"), title: "You closed it", by: .you, space: UUID())
        Disk.drain()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode([Old].self, from: Data(contentsOf: Store.file(name)))
        XCTAssertEqual(old.map(\.title), ["You closed it", "Lun closed it"])
        XCTAssertEqual(old.map(\.url), [url("you"), url("lun")])
        XCTAssertEqual(old.map(\.id), archive.tabs.map(\.id))

        // What Lun closed is written as 0.6.14 writes it, nothing more.
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Store.file(name))) as? [[String: Any]])
        XCTAssertEqual(Set(raw[1].keys), ["id", "url", "title", "closed"])
        XCTAssertEqual(raw[0]["yours"] as? Bool, true)

        // And this reads its own again, who and where included.
        let again = Archive(file: name)
        XCTAssertEqual(again.tabs.map(\.closer), [.you, .lun])
        XCTAssertEqual(again.tabs.map(\.space), archive.tabs.map(\.space))
    }

    // MARK: - room

    func testWhatYouCloseNeverPushesOutWhatLunClosed() {
        let archive = Archive(file: file())
        let start = Date().addingTimeInterval(-7_200)
        for i in 0..<20 { archive.add(url("lun\(i)"), title: "", at: start.addingTimeInterval(Double(i)), by: .lun) }
        archive.together {
            for i in 0..<(Archive.cap + 60) { archive.add(url("you\(i)"), title: "", at: start.addingTimeInterval(60 + Double(i)), by: .you) }
        }
        XCTAssertEqual(archive.tabs.filter { $0.closer == .lun }.count, 20, "every one Lun closed is there still")
        XCTAssertEqual(archive.tabs.filter { $0.closer == .you }.count, Archive.cap)
        XCTAssertFalse(archive.tabs.contains { $0.url == self.url("you59") }, "the oldest of yours went")
        XCTAssertTrue(archive.tabs.contains { $0.url == self.url("you60") })
    }

    func testWhatLunClosesNeverPushesOutWhatYouClosed() {
        let archive = Archive(file: file())
        let start = Date().addingTimeInterval(-7_200)
        for i in 0..<20 { archive.add(url("you\(i)"), title: "", at: start.addingTimeInterval(Double(i)), by: .you) }
        archive.together {
            for i in 0..<(Archive.cap + 60) { archive.add(url("lun\(i)"), title: "", at: start.addingTimeInterval(60 + Double(i)), by: .lun) }
        }
        XCTAssertEqual(archive.tabs.filter { $0.closer == .you }.count, 20)
        XCTAssertEqual(archive.tabs.filter { $0.closer == .lun }.count, Archive.cap)
    }

    func testAPageClosedAgainAndAgainIsOneLineAtItsLastClose() {
        let archive = Archive(file: file())
        let now = Date()
        for i in 0..<40 { archive.add(url("mail"), title: "Inbox \(i)", at: now.addingTimeInterval(Double(i) - 60), by: .you) }
        archive.add(url("other"), title: "Other", at: now.addingTimeInterval(-10), by: .you)
        archive.add(url("mail"), title: "Inbox", at: now, by: .you)
        XCTAssertEqual(archive.tabs.map(\.title), ["Inbox", "Other"])
        XCTAssertEqual(archive.tabs.first?.closed, now)
        // Whoever closed it last.
        archive.add(url("mail"), title: "Inbox", at: now.addingTimeInterval(1), by: .lun)
        XCTAssertEqual(archive.tabs.map(\.closer), [.lun, .you])
    }

    // MARK: - what goes in

    func testATabYouCloseIsYoursAndOneLunClosesIsLuns() throws {
        let browser = window(), tabs = pages(["a", "b", "c"], in: browser)
        tabs[1].name = "My name for it"
        browser.close(tabs[1])
        browser.archive(tabs[2], by: .lun)
        browser.close(tabs[2], by: nil)
        XCTAssertEqual(names(browser), ["c", "b"])
        XCTAssertEqual(browser.archive.tabs.map(\.closer), [.lun, .you])
        XCTAssertEqual(browser.archive.tabs.last?.title, "My name for it")
        XCTAssertEqual(browser.ghosts.count, 2, "both for ⇧⌘T, as before")
    }

    func testTheOnlyTabClosedGoesInToo() {
        let browser = window()
        browser.close(pages(["a"], in: browser)[0])
        XCTAssertEqual(names(browser), ["a"])
    }

    /// Two hundred closed together: the list is told of it, and written, once.
    func testABulkCloseChangesTheListOnce() {
        let browser = window(), archive = browser.archive
        let many = pages((0...200).map { "p\($0)" }, in: browser)
        var told = 0
        let watch = archive.objectWillChange.sink { told += 1 }
        defer { watch.cancel() }

        browser.closeOthers(but: many[0])
        XCTAssertEqual(browser.tabs.map(\.id), [many[0].id])
        XCTAssertEqual(archive.tabs.count, 200)
        XCTAssertEqual(told, 1)
        // Closed from the bottom up, as every close of several is, so that one
        // ⇧⌘T puts them back in order: here they read down as the row did.
        XCTAssertEqual(archive.tabs.map(\.url), (1...200).map { url("p\($0)") })

        let few = pages(["a", "b", "c", "d"], in: browser)
        told = 0
        browser.closeTabsBelow(few[1])
        XCTAssertEqual(told, 1)
        XCTAssertEqual(Set(names(browser).prefix(2)), ["c", "d"])

        told = 0
        browser.clearTabs()
        XCTAssertEqual(told, 1)
        XCTAssertEqual(Set(names(browser).prefix(2)), ["a", "b"])
    }

    // MARK: - what never does

    func testNothingPrivateEmptyOrLunsOwn() {
        let browser = window()
        let secret = Tab(shy: true)
        secret.restore(url: url("secret"), title: "secret")
        let bench = Tab(bench: true)
        bench.restore(url: url("bench"), title: "bench")
        let blank = Tab(configuration: Web.configuration(space: browser.spaceID))
        let page = Tab(configuration: Web.configuration(space: browser.spaceID))
        page.show(InternalPage(.settings))
        let agent = tab("agent", in: browser), popup = tab("popup", in: browser), stays = tab("stays", in: browser)
        agent.agent = true
        popup.popup = true
        browser.showRow([stays, secret, bench, blank, page, agent, popup], active: stays.id)
        for each in [secret, bench, blank, page, agent, popup] { browser.close(each) }
        XCTAssertEqual(names(browser), [])
        // Nor should Lun ever be the one to close them.
        for each in [secret, bench, blank, page, agent, popup] { browser.archive(each, by: .lun) }
        XCTAssertEqual(names(browser), [])
    }

    func testNothingWhileLunKeepsNoHistory() {
        let browser = window(), tabs = pages(["a", "b"], in: browser)
        Shared.prefs.keepsHistory = false
        browser.close(tabs[1])
        XCTAssertEqual(names(browser), [])
    }

    /// Its page, an extension or a small window: not a tab you closed.
    func testNothingYouDidNotCloseYourself() {
        let browser = window(), tabs = pages(["a", "b", "c"], in: browser)
        browser.prepare(tabs[1])
        tabs[1].opener = tabs[0].id
        browser.webViewDidClose(tabs[1].web)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0].id, tabs[2].id], "the page closed itself")
        browser.close(tabs[2], by: nil)
        browser.rememberLifted(tab("small", in: browser))
        XCTAssertEqual(names(browser), [])
        XCTAssertTrue(browser.ghosts.contains { $0.url == self.url("small") }, "⇧⌘T has it as before")
    }

    func testClosingAWindowPutsNothingIn() throws {
        let stays = window(), browser = window()
        pages(["x"], in: stays)
        pages(["a", "b", "c"], in: browser)
        Browsers.closing(try XCTUnwrap(browser.window))
        XCTAssertEqual(names(stays), [])
        // A quit, or a window discarded, lets the pages go as they stand.
        pages(["d", "e"], in: stays)
        stays.closeAll()
        XCTAssertEqual(names(stays), [])
    }

    /// The window back with Start with a fresh window on: its tabs went with
    /// the window, not one by one.
    func testAFreshWindowsClearedTabsAreNotYours() {
        let browser = window()
        pages(["a", "b", "c"], in: browser)
        browser.startFreshAgain()
        XCTAssertEqual(names(browser), [])
        XCTAssertEqual(browser.recentlyClosed.count, 1, "one ⇧⌘T brings them back")
    }

    func testMovingATabAndDeletingASpacePutNothingIn() {
        let shared = space("Shared", shares: true)
        let browser = window(), tabs = pages(["a", "b"], in: browser)
        browser.move(tabs[1], toSpace: shared)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[0].id])
        XCTAssertEqual(names(browser), [])
        browser.deleteSpace(shared)
        XCTAssertEqual(names(browser), [], "File › Bring Back a Space has it")
    }

    // MARK: - out again

    func testBackWithShiftCommandTItLeaves() {
        let browser = window(), tabs = pages(["a", "b", "c"], in: browser)
        browser.close(tabs[1])
        browser.close(tabs[2])
        browser.reopen()
        XCTAssertEqual(names(browser), ["b"])
        browser.reopen()
        XCTAssertEqual(names(browser), [])
    }

    func testBackWithCommandZItLeaves() {
        let browser = window(), tabs = pages(["a", "b", "pin"], in: browser)
        browser.close(tabs[1])
        XCTAssertTrue(browser.canUndoClose)
        browser.undoClose()
        XCTAssertEqual(names(browser), [])

        // A pin its row's cross took away: a pin again, and no line.
        browser.pin(tabs[2])
        tabs[2].rest(at: nil)
        browser.removePin(tabs[2])
        XCTAssertEqual(names(browser), ["pin"])
        browser.undoClose()
        XCTAssertEqual(names(browser), [])
        XCTAssertNotNil(browser.tabs.first { $0.address == self.url("pin") }?.pin)
    }

    func testBackFromRecentlyClosedItLeaves() throws {
        let browser = window(), tabs = pages(["a", "b", "c", "d"], in: browser)
        browser.close(tabs[1])
        browser.closeTabsBelow(tabs[0])
        XCTAssertEqual(Set(names(browser)), ["b", "c", "d"])
        // The two closed together, back together.
        browser.reopen(try XCTUnwrap(browser.recentlyClosed.first))
        XCTAssertEqual(names(browser), ["b"])
        browser.reopen(try XCTUnwrap(browser.recentlyClosed.last))
        XCTAssertEqual(names(browser), [])
    }

    /// Opened from the Archive, ⇧⌘T doesn't bring a second one: not here,
    /// and not in the window it was closed in.
    func testOpenedFromTheArchiveItIsNotOfferedAgain() throws {
        let browser = window(), other = window()
        browser.close(pages(["a", "b", "c"], in: browser)[1])
        other.close(pages(["x", "b"], in: other)[1])
        browser.close(try XCTUnwrap(browser.tabs.first { $0.address == self.url("c") }))
        XCTAssertEqual(names(browser), ["c", "b"])

        let line = try XCTUnwrap(browser.archive.tabs.last)
        browser.bringBack(.tab(line))

        XCTAssertEqual(names(browser), ["c"])
        XCTAssertTrue(browser.tabs.contains { $0.address == self.url("b") })
        XCTAssertEqual(browser.ghosts.map(\.url), [url("c")])
        XCTAssertEqual(other.ghosts.map(\.url), [])
    }

    func testReopenAllBringsADayBackWithOneTabInFront() throws {
        Shared.prefs.lazyTabs = true
        let browser = window(), tabs = pages(["a", "b", "c", "d"], in: browser)
        let group = browser.addTabGroup(containing: tabs[3])
        browser.renameTabGroup(group, to: "Trip")
        browser.putGroupAway(group)
        browser.close(tabs[1])
        browser.close(tabs[2])
        browser.bringBack(browser.archiveLines(browser.archive))
        XCTAssertEqual(browser.archiveLines(browser.archive).count, 0)
        XCTAssertEqual(Set(browser.tabs.compactMap(\.address)), Set(["a", "b", "c", "d"].map { self.url($0) }))
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Trip"])
        XCTAssertEqual(browser.active?.address, url("c"), "the last one closed is in front")
        XCTAssertEqual(browser.tabs.first { $0.address == self.url("b") }?.asleep, true, "the rest wait")
        XCTAssertTrue(browser.ghosts.isEmpty)
    }

    // MARK: - clearing

    func testClearHistoryEmptiesIt() {
        let browser = window(), tabs = pages(["a", "b", "c"], in: browser)
        browser.close(tabs[1])
        browser.archive(tabs[2], by: .lun)
        browser.clearHistory()
        XCTAssertEqual(names(browser), [])
    }

    func testClearingARangeTakesOnlyThatTimes() {
        let browser = window(), tabs = pages(["a", "b", "c", "d"], in: browser)
        browser.close(tabs[1])
        let cutoff = pause()
        browser.close(tabs[2])
        browser.archive(tabs[3], by: .lun)
        browser.clearHistory(range: .lastHour, now: cutoff.addingTimeInterval(3_600))
        XCTAssertEqual(names(browser), ["b"])
    }

    /// A signed-out space keeps a history of its own: cleared, what was
    /// closed there goes, and nothing else; and the other way round.
    func testOneSpacesHistoryTakesOnlyItsOwn() {
        let apart = space("Apart"), shared = space("Shared", shares: true)
        let browser = window()
        browser.close(pages(["a", "b"], in: browser)[1])
        browser.enter(shared)
        browser.close(pages(["c", "d"], in: browser)[1])
        browser.enter(apart)
        browser.close(pages(["secret", "secret-2"], in: browser)[1])
        XCTAssertEqual(names(browser), ["secret-2", "d", "b"])
        XCTAssertEqual(browser.archive.tabs.map(\.space), [apart, nil, nil])

        browser.clearHistory(in: apart)
        XCTAssertEqual(names(browser), ["d", "b"])

        browser.close(pages(["secret", "secret-3"], in: browser)[1])
        browser.clearHistory(in: Space.firstID)
        XCTAssertEqual(names(browser), ["secret-3"])

        let cutoff = pause()
        browser.close(pages(["secret", "secret-4"], in: browser)[1])
        browser.clearHistory(in: apart, range: .lastHour, now: cutoff.addingTimeInterval(3_600))
        XCTAssertEqual(names(browser), ["secret-3"])
    }

    func testClearingLeavesAnotherProfilesAndDeletingOneTakesItsOwn() {
        let work = Profiles.shared.add(named: "Work")
        let browser = window(), theirs = window(in: work.home)
        browser.close(pages(["a", "b"], in: browser)[1])
        theirs.close(pages(["x", "y"], in: theirs)[1])
        browser.clearHistory()
        XCTAssertEqual(names(browser), [])
        XCTAssertEqual(names(theirs), ["y"])

        browser.close(pages(["a", "b"], in: browser)[1])
        let file = Store.file(Archive.fileName(of: work.id))
        Disk.drain()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        Profiles.shared.delete(work.id)
        Disk.drain()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(names(browser), ["b"])
    }

    /// A signed-out space deleted for good: its history goes, and with it
    /// what was closed there.
    func testASignedOutSpaceErasedTakesItsOwn() {
        let apart = space("Apart")
        let browser = window()
        browser.close(pages(["a", "b"], in: browser)[1])
        browser.enter(apart)
        browser.close(pages(["secret", "secret-2"], in: browser)[1])
        browser.enter(Space.firstID)
        browser.deleteSpace(apart)
        XCTAssertEqual(names(browser), ["b"])
    }

    /// Signing out takes the sign-ins, not where you have been.
    func testSigningOutLeavesIt() {
        let browser = window()
        browser.close(pages(["a", "b"], in: browser)[1])
        browser.clearSites()
        XCTAssertEqual(names(browser), ["b"])
    }

    // MARK: - groups

    func testAGroupPutAwayIsOneLineAmongTheTabs() throws {
        let browser = window(), tabs = pages(["a", "b", "c", "d", "e"], in: browser)
        browser.close(tabs[1])
        pause()
        let group = browser.addTabGroup(containing: tabs[2])
        browser.move(tabs[3], toGroup: group)
        browser.renameTabGroup(group, to: "Trip")
        browser.setTabGroupColour(group, to: 3)
        browser.putGroupAway(group)
        pause()
        browser.close(tabs[4])

        let lines = browser.archiveLines(browser.archive)
        XCTAssertEqual(lines.map(\.label), ["e", "Trip", "b"], "by when each left, no line for a group's page")
        XCTAssertEqual(names(browser), ["e", "b"])
        XCTAssertEqual(lines[1].about, "2 pages")
        XCTAssertEqual(ArchiveLine.count(lines), "2 tabs, 1 group")
        guard case .group(let away) = lines[1] else { return XCTFail("Trip is a group") }
        XCTAssertEqual(away.colour, 3)

        // Found by its name, or by a page in it.
        XCTAssertEqual(browser.archiveLines(browser.archive, matching: "trip").map(\.label), ["Trip"])
        XCTAssertEqual(browser.archiveLines(browser.archive, matching: "c.example").map(\.label), ["Trip"])

        // Clearing the tabs, or the history, isn't letting go of a group.
        browser.clearHistory()
        XCTAssertEqual(browser.archiveLines(browser.archive).map(\.label), ["Trip"])

        browser.bringBack(lines[1])
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Trip"])
        XCTAssertEqual(browser.archiveLines(browser.archive).count, 0)
    }

    func testAGroupIsLetGoOfOnlyWhenYouSaySo() throws {
        let browser = window(), tabs = pages(["a", "b"], in: browser)
        let group = browser.addTabGroup(containing: tabs[1])
        browser.renameTabGroup(group, to: "Trip")
        browser.putGroupAway(group)
        let line = try XCTUnwrap(browser.archiveLines(browser.archive).first)
        Ask.testing = false
        browser.letGo(line, from: browser.archive)
        XCTAssertEqual(browser.groupsAway.map(\.name), ["Trip"])
        Ask.testing = true
        browser.letGo(line, from: browser.archive)
        XCTAssertEqual(browser.groupsAway.map(\.name), [])
        XCTAssertEqual(browser.tabGroups.count, 0, "gone, not back")
    }

    func testAGroupIsListedInTheSpaceItWasPutAwayFrom() {
        let shared = space("Shared", shares: true)
        let browser = window(), tabs = pages(["a", "b"], in: browser)
        let group = browser.addTabGroup(containing: tabs[1])
        browser.putGroupAway(group)
        XCTAssertEqual(browser.archiveLines(browser.archive).count, 1)
        browser.enter(shared)
        XCTAssertEqual(browser.archiveLines(browser.archive).count, 0)
        browser.enter(Space.firstID)
        XCTAssertEqual(browser.archiveLines(browser.archive).count, 1)
        Shared.prefs.usesTabGroups = false
        XCTAssertEqual(browser.archiveLines(browser.archive).count, 0, "with groups off there is no row to bring one back to")
    }

    /// The Archive is where they are now, and not the column's menu as well.
    func testTheColumnsMenuHasNoGroupsPutAway() {
        let browser = window(), tabs = pages(["a", "b"], in: browser)
        let group = browser.addTabGroup(containing: tabs[1])
        browser.renameTabGroup(group, to: "Trip")
        browser.putGroupAway(group)
        for strip in [false, true] {
            let titles = ColumnMenu.make(for: browser, strip: strip).items.map(\.title)
            XCTAssertFalse(titles.contains("Put-Away Groups"), "\(titles)")
            XCTAssertFalse(titles.contains("Trip"), "\(titles)")
        }
    }

    // MARK: - the list

    func testTheDaysAndWhatIsSaidOfEach() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12)))
        let lines = [(0.0, true), (3_600, false), (86_400, true), (3 * 86_400, false)].enumerated().map { index, tab in
            ArchiveLine.tab(Archived(url: url("p\(index)"), title: "", closed: now.addingTimeInterval(-tab.0), yours: tab.1 ? true : nil))
        }
        let days = ArchiveDay.all(lines, now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.title), ["Today", "Yesterday", "25 December"])
        XCTAssertEqual(days.map(\.lines.count), [2, 1, 1])
        XCTAssertEqual(lines.map(\.byLun), [false, true, false, true], "said only of what Lun closed")
        XCTAssertEqual(ArchiveLine.count(Array(lines.prefix(1))), "1 tab")
        XCTAssertEqual(ArchiveLine.count([]), "0 tabs")
    }

    func testAnEmptyOneSaysWhatLandsThere() {
        let browser = window()
        XCTAssertEqual(browser.archiveAwaits, "Tabs you close and groups you archive show here.")
        Shared.prefs.usesTabGroups = false
        XCTAssertEqual(browser.archiveAwaits, "Tabs you close show here.")
        Shared.prefs.keepsHistory = false
        XCTAssertTrue(browser.archiveAwaits.contains("keeps no history"), browser.archiveAwaits)
    }

    // MARK: - the pieces

    private func url(_ name: String) -> URL { URL(string: "https://\(name).example/")! }

    /// What this window's Archive holds of tabs, by name, newest first.
    private func names(_ browser: Browser) -> [String] {
        browser.archive.tabs.map { String(($0.url.host() ?? "").dropLast(".example".count)) }
    }

    private func file() -> String {
        let name = "archive-one-\(UUID().uuidString).json"
        files.append(name)
        return name
    }

    /// A moment that nothing before it and nothing after it shares.
    @discardableResult
    private func pause() -> Date {
        Thread.sleep(forTimeInterval: 0.02)
        defer { Thread.sleep(forTimeInterval: 0.02) }
        return Date()
    }

    /// Signed out of the others, with a history of its own, or sharing it.
    private func space(_ name: String, shares: Bool = false) -> UUID {
        let space = Space(id: UUID(), name: name, colour: 1, sharesSignIns: shares)
        Spaces.write(Spaces.read() + [space])
        return space.id
    }

    /// A browser with a window of its own far off every screen, never
    /// ordered in, known to Browsers as a window made by Browsers.open is.
    private func window(in space: UUID = Space.firstID) -> Browser {
        let browser = Browser(record: WindowRecord(space: space))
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

    private func tab(_ name: String, in browser: Browser) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: url(name), title: name)
        return tab
    }

    /// The space on screen's row, these pages alone, asleep.
    @discardableResult
    private func pages(_ names: [String], in browser: Browser) -> [Tab] {
        let tabs = names.map { tab($0, in: browser) }
        browser.showRow(tabs, active: tabs[0].id)
        return tabs
    }
}
