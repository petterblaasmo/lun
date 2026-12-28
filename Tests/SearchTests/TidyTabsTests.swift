import AppKit
import XCTest
@testable import Search

/// Duplicate tabs closed and a site's tabs grouped (TidyTabs.swift).
@MainActor
final class TidyTabsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// A row of tabs asleep on these addresses, looked at in this order,
    /// after an empty tab that is in front.
    private func withRow(_ addresses: [String], privately: Bool = false, _ body: (Browser, [Tab]) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord(), privately: privately)
        let saved = browser.prefs.usesTabGroups
        defer {
            browser.closeAll()
            browser.prefs.usesTabGroups = saved
        }
        browser.prefs.usesTabGroups = true
        let made = try addresses.map { address in
            let tab = privately ? Tab(shy: true) : Tab(configuration: Web.configuration(space: browser.spaceID))
            browser.prepare(tab)
            tab.restore(url: try XCTUnwrap(URL(string: address)), title: address)
            browser.insert(tab, at: browser.tabs.count)
            return tab
        }
        try body(browser, made)
    }

    private func titles(_ browser: Browser) -> [String] { TidyTabs.lines(for: browser).map(\.title) }

    // MARK: - doubles

    func testAFragmentOnlyCountsWhereItIsAPage() {
        func same(_ one: String, _ other: String) -> Bool {
            TidyTabs.page(URL(string: one)!) == TidyTabs.page(URL(string: other)!)
        }
        XCTAssertTrue(same("https://a.example/guide", "https://a.example/guide#install"))
        XCTAssertTrue(same("https://a.example/guide#use", "https://A.example/guide#install"))
        XCTAssertFalse(same("https://a.example/app#/one", "https://a.example/app#/two"))
        XCTAssertFalse(same("https://a.example/app#!one", "https://a.example/app"))
        XCTAssertFalse(same("https://mail.example/u/0/#inbox", "https://mail.example/u/0/#sent"))
        XCTAssertFalse(same("https://a.example/#inbox", "https://a.example/"))
        XCTAssertFalse(same("https://a.example/list?page=1", "https://a.example/list?page=2"))
        XCTAssertFalse(same("http://localhost:3000/a", "http://localhost:4000/a"))
    }

    func testClosesAllButOneAndOneStepBringsThemBack() throws {
        try withRow(["https://a.example/1", "https://b.example/", "https://a.example/1", "https://a.example/1",
                     "https://c.example/", "https://b.example/"]) { browser, made in
            let before = browser.tabs.compactMap(\.address)
            XCTAssertEqual(titles(browser), ["Close 3 Duplicate Tabs", "Group Tabs by Site"])
            browser.closeDuplicateTabs()
            XCTAssertEqual(browser.tabs.compactMap(\.address?.absoluteString).sorted(),
                           ["https://a.example/1", "https://b.example/", "https://c.example/"])
            XCTAssertEqual(browser.reopenTitle, "Reopen 3 Closed Tabs")
            XCTAssertTrue(TidyTabs.lines(for: browser).isEmpty)
            browser.reopen()
            XCTAssertEqual(browser.tabs.compactMap(\.address), before)
            XCTAssertTrue(browser.ghosts.isEmpty)
            _ = made
        }
    }

    func testTheOneUsedLastIsKept() throws {
        try withRow(["about:blank#a", "about:blank#b", "https://127.0.0.1:9/"]) { browser, made in
            // Gone to and left again, the first after the second.
            for tab in [made[1], made[0], made[2]] { browser.select(tab) }
            for tab in made.prefix(2) { tab.restore(url: URL(string: "https://127.0.0.1:9/same")!, title: "Same") }
            XCTAssertEqual(browser.duplicateTabs().map(\.id), [made[1].id])
            // And in front beats them all.
            browser.select(made[1])
            XCTAssertEqual(browser.duplicateTabs().map(\.id), [made[0].id])
            XCTAssertEqual(titles(browser).first, "Close Duplicate Tab")
        }
    }

    func testWhatIsKeptOnPurposeStays() throws {
        let page = "https://127.0.0.1:9/1"
        try withRow([page, page, page, page]) { browser, made in
            XCTAssertEqual(browser.duplicateTabs().count, 3)
            made[0].name = "Mine"
            XCTAssertFalse(browser.duplicateTabs().contains { $0 === made[0] })
            made[0].name = nil
            made[1].agentWorking = true
            XCTAssertFalse(browser.duplicateTabs().contains { $0 === made[1] })
            made[1].agentWorking = false
            made[2].recording = true
            XCTAssertFalse(browser.duplicateTabs().contains { $0 === made[2] })
            made[2].recording = false
            // In a group, for one outside it; two in the same group are two.
            _ = try XCTUnwrap(browser.addTabGroup(containing: [made[0], made[1]]))
            browser.editingGroupID = nil
            XCTAssertEqual(browser.duplicateTabs().map(\.id), [made[2].id], "the newest stays, and so does the group")
            browser.select(made[0])
            XCTAssertEqual(Set(browser.duplicateTabs().map(\.id)), Set(made.dropFirst().map(\.id)))
            browser.move([made[0], made[1]], toGroup: nil)
            // A pin at rest isn't a page that is open.
            browser.pin(made[3])
            defer { browser.unpin(made[3]) }
            XCTAssertFalse(browser.duplicateTabs().contains { $0 === made[3] })
        }
    }

    func testNothingInAPrivateWindow() throws {
        let page = "https://127.0.0.1:9/1"
        try withRow([page, page, page], privately: true) { browser, _ in
            XCTAssertTrue(TidyTabs.lines(for: browser).isEmpty, "closed there, nothing could bring it back")
        }
    }

    // MARK: - sites

    func testNamesAsLunNamesSites() {
        XCTAssertEqual(TidyTabs.name(of: "github.com"), "GitHub")
        XCTAssertEqual(TidyTabs.name(of: "news.acme.co.uk"), "Acme")
        XCTAssertEqual(TidyTabs.name(of: "localhost:3000"), "localhost:3000")
        XCTAssertEqual(TidyTabs.name(of: "192.168.1.4"), "192.168.1.4")
        XCTAssertEqual(TidyTabs.site(URL(string: "https://www.Acme.example/a")!), "acme.example")
        XCTAssertNil(TidyTabs.site(URL(string: "about:blank")!))
    }

    func testThreeLooseTabsOfASiteMakeAGroupInOneStep() throws {
        try withRow(["https://acme.example/1", "https://two.example/1", "https://www.acme.example/2", "https://two.example/2",
                     "https://acme.example/3", "https://three.example/1", "https://three.example/2", "https://three.example/3"]) { browser, made in
            let row = browser.tabs.map(\.id)
            let mine = browser.addTabGroup(containing: made[7])
            browser.renameTabGroup(mine, to: "Kept")
            browser.editingGroupID = nil
            let before = browser.tabs.map(\.id)
            XCTAssertEqual(browser.tabsBySite().map(\.site), ["acme.example"], "two.example has two, three.example two loose")
            XCTAssertEqual(titles(browser), ["Group Tabs by Site"])

            browser.groupTabsBySite()
            XCTAssertEqual(browser.tabGroups.map(\.name), ["Kept", "Acme"])
            let acme = try XCTUnwrap(browser.tabGroups.last)
            XCTAssertNil(acme.colour, "as a new group is")
            XCTAssertEqual(browser.tabs(in: acme.id).map(\.id), [made[0], made[2], made[4]].map(\.id))
            XCTAssertEqual(made[7].groupID, mine, "left where it was")
            XCTAssertNil(browser.editingGroupID, "named already")
            XCTAssertTrue(TidyTabs.lines(for: browser).isEmpty)

            browser.undoMove()
            XCTAssertEqual(browser.tabs.map(\.id), before)
            XCTAssertEqual(browser.tabGroups.map(\.name), ["Kept"])
            XCTAssertEqual(row.count, browser.tabs.count)
        }
    }

    func testMoreOfASiteJoinItsGroupAndNamesakesGoByAddress() throws {
        try withRow((1...3).map { "https://docs.acme.example/\($0)" } + (1...3).map { "https://mail.acme.example/\($0)" }
                    + (4...6).map { "https://two.example/\($0)" }) { browser, made in
            browser.groupTabsBySite()
            XCTAssertEqual(browser.tabGroups.map(\.name), ["docs.acme.example", "mail.acme.example", "Two"])
            browser.move(Array(made.suffix(2)), toGroup: nil)
            let another = Tab(configuration: Web.configuration(space: browser.spaceID))
            browser.prepare(another)
            another.restore(url: URL(string: "https://two.example/7")!, title: "Seven")
            browser.insert(another, at: browser.tabs.count)
            browser.groupTabsBySite()
            XCTAssertEqual(browser.tabGroups.count, 3, "the group it has already")
            XCTAssertEqual(browser.tabs(in: browser.tabGroups.last?.id).count, 4)
        }
    }

    func testOnlyWithTabGroups() throws {
        try withRow((1...3).map { "https://acme.example/\($0)" }) { browser, _ in
            XCTAssertEqual(titles(browser), ["Group Tabs by Site"])
            browser.prefs.usesTabGroups = false
            XCTAssertTrue(TidyTabs.lines(for: browser).isEmpty)
        }
    }
}
