import AppKit
import XCTest
@testable import Search

/// A coding agent's plan for your tabs (AgentArrange): what is read from its
/// request and what is turned away, what is left alone and why, and the plan
/// carried out and taken back in one step. The question itself, over a real
/// `lun mcp`, is checked in a hidden probe by Tests/agent_arrange.py.
@MainActor
final class AgentArrangeTests: XCTestCase {
    private var browsers: [Browser] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        Browser.lastMove = nil
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    // MARK: reading a plan

    private func refused(_ request: [String: Any], _ code: String = "bad_request", saying words: String = "",
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try AgentPlan(request), file: file, line: line) { error in
            let refusal = error as? AgentRefusal
            XCTAssertEqual(refusal?.code, code, file: file, line: line)
            XCTAssertTrue(words.isEmpty || refusal?.message.contains(words) == true, refusal?.message ?? "", file: file, line: line)
        }
    }

    func testAPlanIsRead() throws {
        let plan = try AgentPlan(["groups": [["name": "Trip to Rome", "colour": "Blue", "tabs": ["p1", "p2", "p1"]], ["name": "Work", "tabs": ["p3"]]],
                                  "rename": [["page": "p1", "name": "Flights"]], "archive": ["p4", "p4"]])
        XCTAssertEqual(plan.groups, [.init(name: "Trip to Rome", colour: 1, tabs: ["p1", "p2"]), .init(name: "Work", colour: nil, tabs: ["p3"])])
        XCTAssertEqual(plan.rename, [.init(page: "p1", name: "Flights")])
        XCTAssertEqual(plan.archive, ["p4"])
        XCTAssertEqual(plan.pages, ["p1", "p2", "p3", "p4"], "each tab once")
    }

    func testAnEmptyPlanIsTurnedAway() {
        refused([:], saying: "needs groups, rename or archive")
        refused(["groups": [[String: Any]](), "rename": [[String: Any]](), "archive": [String]()])
        refused(["groups": NSNull(), "archive": NSNull()])
        refused(["groups": [["name": "Work", "tabs": [String]()]]], saying: "page handles")
        refused(["groups": "p1"], saying: "list of objects")
        refused(["archive": [1, 2]], saying: "page handles")
    }

    func testOneTabHasOnePlace() {
        refused(["groups": [["name": "A", "tabs": ["p1"]], ["name": "B", "tabs": ["p1"]]]], saying: "p1 is both in “A” and in “B”")
        refused(["groups": [["name": "A", "tabs": ["p1"]]], "archive": ["p1"]], saying: "one place")
        refused(["rename": [["page": "p1", "name": "A"]], "archive": ["p1"]], saying: "one place")
        refused(["rename": [["page": "p1", "name": "A"], ["page": "p1", "name": "B"]]], saying: "two new names")
        refused(["groups": [["name": "Work", "tabs": ["p1"]], ["name": "work", "tabs": ["p2"]]]], saying: "Two groups")
    }

    func testNamesAreCleanedAndCapped() throws {
        func name(_ text: String) throws -> String {
            try AgentPlan(["groups": [["name": text, "tabs": ["p1"]]]]).groups[0].name
        }
        XCTAssertEqual(try name("  Trip\n\tto   Rome  "), "Trip to Rome", "on one line")
        XCTAssertEqual(try name("Wo\u{202E}rk\u{0007}\u{200B}"), "Work", "nothing that turns it round or hides in it")
        XCTAssertEqual(try name(String(repeating: "a", count: 5000)).count, AgentPlan.longest)
        XCTAssertEqual(try name("👩‍💻 Work ❤️"), "👩‍💻 Work ❤️", "an emoji keeps its parts")
        XCTAssertEqual(try name("**Work** <b>now</b>"), "**Work** <b>now</b>", "never markup: said as it is written")
        for empty in ["", "   ", "\u{200B}\u{2060}", "\u{3164}", "\u{202E}"] {
            refused(["groups": [["name": empty, "tabs": ["p1"]]]], saying: "needs a name")
            refused(["rename": [["page": "p1", "name": empty]]], saying: "new name")
        }
    }

    func testColoursAreTheGroupsOwn() throws {
        for (at, colour) in AgentPlan.colours.enumerated() {
            XCTAssertEqual(try AgentPlan(["groups": [["name": "A", "colour": colour, "tabs": ["p1"]]]]).groups[0].colour, at)
        }
        XCTAssertEqual(AgentPlan.colours.count, Spaces.colours.count)
        refused(["groups": [["name": "A", "colour": "mauve", "tabs": ["p1"]]]], saying: "none, blue, green, orange, red, violet")
        refused(["groups": [["name": "A", "colour": 2, "tabs": ["p1"]]]], saying: "colour")
    }

    func testTooMuchIsTurnedAway() {
        let groups = (0...AgentPlan.mostGroups).map { ["name": "G\($0)", "tabs": ["p\($0)"]] as [String: Any] }
        refused(["groups": groups], "too_many")
        refused(["archive": (0...AgentPlan.mostTabs).map { "p\($0)" }], "too_many")
        refused(["rename": (0...AgentPlan.mostTabs).map { ["page": "p\($0)", "name": "N"] }], "too_many")
    }

    // MARK: held against the tabs

    private let work = UUID(), trips = UUID()
    private var there: [TabGroup] { [TabGroup(id: work, name: "Work", collapsed: true, colour: 2), TabGroup(id: trips, name: "Trips", collapsed: false)] }

    private func settled(_ request: [String: Any], _ facts: [String: AgentTabFacts]) throws -> AgentPlanSettled {
        AgentPlanSettled(try AgentPlan(request), tabs: facts, groups: there)
    }

    func testWhatIsLeftAloneIsNamedWithWhy() throws {
        let facts: [String: AgentTabFacts] = ["p1": .init(stays: "in front"), "p2": .init(stays: "pinned"), "p3": .init(),
                                              "p4": .init(keeps: "the archive can't keep this page")]
        let work = try settled(["groups": [["name": "New", "tabs": ["p1", "p3", "p9"]]], "rename": [["page": "p2", "name": "Mail"], ["page": "p4", "name": "Map"]],
                                "archive": [String]()], facts)
        XCTAssertEqual(work.groups, [.init(id: nil, name: "New", colour: nil, tabs: ["p3"])])
        XCTAssertEqual(work.rename.map(\.page), ["p4"], "one the archive can't take may still be renamed")
        XCTAssertEqual(work.left, [.init(page: "p1", why: "in front"), .init(page: "p9", why: AgentPlanSettled.unknown), .init(page: "p2", why: "pinned")])

        let away = try settled(["archive": ["p3", "p4"]], facts)
        XCTAssertEqual(away.archive, ["p3"])
        XCTAssertEqual(away.left, [.init(page: "p4", why: "the archive can't keep this page")])
    }

    func testAGroupAlreadyThereIsAddedTo() throws {
        let facts: [String: AgentTabFacts] = ["p1": .init(group: work), "p2": .init(), "p3": .init(group: trips)]
        let plan = try settled(["groups": [["name": "work", "tabs": ["p1", "p2", "p3"]]]], facts)
        XCTAssertEqual(plan.groups, [.init(id: work, name: "Work", colour: nil, tabs: ["p2", "p3"])], "by your own name for it, its colour kept")
        XCTAssertTrue(plan.left.isEmpty)
        // A colour alone, for one that has its tabs already.
        XCTAssertEqual(try settled(["groups": [["name": "Work", "colour": "red", "tabs": ["p1"]]]], facts).groups,
                       [.init(id: work, name: "Work", colour: 4, tabs: [])])
        XCTAssertTrue(try settled(["groups": [["name": "Work", "colour": "green", "tabs": ["p1"]]]], facts).isEmpty)
    }

    func testASplitGoesWholeOrNotAtAll() throws {
        let pair: [String: AgentTabFacts] = ["p1": .init(beside: ["p2"]), "p2": .init(beside: ["p1"]), "p3": .init()]
        XCTAssertEqual(try settled(["groups": [["name": "A", "tabs": ["p1", "p2"]]]], pair).groups.first?.tabs, ["p1", "p2"])
        let half = try settled(["groups": [["name": "A", "tabs": ["p1", "p3"]]]], pair)
        XCTAssertEqual(half.groups.first?.tabs, ["p3"])
        XCTAssertEqual(half.left, [.init(page: "p1", why: "in Split View with p2, which isn't going with it")])
        let front: [String: AgentTabFacts] = ["p1": .init(beside: ["p2"]), "p2": .init(stays: "something typed in it isn't sent", beside: ["p1"])]
        let none = try settled(["archive": ["p1", "p2"]], front)
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(none.left.map(\.page), ["p1", "p2"])
        // A new name says nothing of where it stands.
        XCTAssertEqual(try settled(["rename": [["page": "p1", "name": "One"]]], pair).rename.count, 1)
    }

    /// Looked at again as you say yes: less may be left of it, never more
    /// than you were shown.
    func testAYesIsOnlyToWhatWasShown() throws {
        let first: [String: AgentTabFacts] = ["p1": .init(stays: "in front"), "p2": .init(), "p3": .init(), "p4": .init(group: work)]
        let shown = try settled(["groups": [["name": "Work", "colour": "red", "tabs": ["p1", "p2", "p4"]]], "archive": ["p3"]], first)
        XCTAssertEqual(shown.groups, [.init(id: work, name: "Work", colour: 4, tabs: ["p2"])])
        // The one in front let go of, one in the group taken out of it, and
        // the one to archive come to instead.
        let later: [String: AgentTabFacts] = ["p1": .init(), "p2": .init(), "p3": .init(stays: "in front"), "p4": .init()]
        let now = shown.held(against: later, groups: there)
        XCTAssertEqual(now.groups, shown.groups)
        XCTAssertEqual(now.archive, [])
        XCTAssertEqual(now.left.map(\.page), ["p1", "p3"], "both looks' reasons")
        // Its group gone meanwhile: made again, by the name shown.
        XCTAssertEqual(shown.held(against: later, groups: []).groups, [.init(id: nil, name: "Work", colour: 4, tabs: ["p2"])])
        // Nothing left of it.
        XCTAssertTrue(shown.held(against: [:], groups: there).isEmpty)
    }

    func testNothingLeftSaysWhy() throws {
        let none = try settled(["archive": ["p1", "p2"]], ["p1": .init(stays: "in front")])
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(none.refusal().code, "nothing_to_arrange")
        XCTAssertTrue(none.refusal().message.contains("p1: in front"), none.refusal().message)
        let same = try settled(["rename": [["page": "p1", "name": "Mail"]]], ["p1": .init(name: "Mail")])
        XCTAssertTrue(same.isEmpty)
        XCTAssertTrue(same.refusal().message.contains("that way already"), same.refusal().message)
        let many = try settled(["archive": (1...30).map { "p\($0)" }], [:])
        XCTAssertTrue(many.refusal().message.contains("and 20 more"), many.refusal().message)
    }

    // MARK: the tabs themselves

    func testWhyATabOfYoursStays() {
        let browser = makeBrowser(), t = browser.tabs, agent = UUID(), arrange = AgentArrange.shared
        browser.select(t[0])
        XCTAssertEqual(arrange.stays(t[0], agent, browser), "in front")
        XCTAssertNil(arrange.stays(t[1], agent, browser))
        t[1].noisy = true
        XCTAssertEqual(arrange.stays(t[1], agent, browser), "playing sound")
        t[2].pin = "T"
        XCTAssertEqual(arrange.stays(t[2], agent, browser), "pinned")
        XCTAssertEqual(arrange.stays(t[3], agent, browser, typed: [t[3].id: "something typed in it isn't sent"]), "something typed in it isn't sent")
        XCTAssertNil(browser.notArchived(t[4]))
        XCTAssertNotNil(browser.notArchived(t[6]), "a page with no address on the web isn't kept, so it isn't closed")
    }

    func testAPlanIsCarriedOutAndTakenBackInOneStep() throws {
        let browser = makeBrowser(), t = browser.tabs
        browser.archive.clear()
        let old = browser.addTabGroup(containing: t[1])
        browser.editingGroupID = nil
        browser.renameTabGroup(old, to: "Old")
        browser.toggleTabGroup(old)
        t[5].name = "Mine"
        browser.select(t[0])
        let before = state(browser)
        let handles = Dictionary(uniqueKeysWithValues: t.enumerated().map { ("p\($0.offset)", $0.element.id) })
        func facts() -> [String: AgentTabFacts] {
            Dictionary(uniqueKeysWithValues: t.enumerated().map { ("p\($0.offset)", AgentTabFacts(group: browser.group(of: $0.element), name: $0.element.name)) })
        }
        let work = AgentPlanSettled(try AgentPlan(["groups": [["name": "Trip", "colour": "orange", "tabs": ["p3", "p2"]], ["name": "old", "tabs": ["p4"]]],
                                                   "rename": [["page": "p2", "name": "Two"], ["page": "p5", "name": "Yours"]], "archive": ["p1"]]),
                                    tabs: facts(), groups: browser.tabGroups)
        XCTAssertEqual(browser.groupsEmptied(by: work, handles: handles), [], "Old gets one as it loses one")

        let said = browser.arrange(work, handles: handles)
        XCTAssertEqual(said["archived"] as? [String], ["p1"])
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Old", "Trip"])
        XCTAssertEqual(browser.tabGroups.map(\.collapsed), [true, false], "a folded one stays folded")
        XCTAssertEqual(browser.tabGroups.last?.colour, 3)
        XCTAssertEqual(browser.tabs(in: browser.tabGroups[1].id).map(\.id), [t[3].id, t[2].id], "in the plan's order")
        XCTAssertEqual([t[2].name, t[5].name], ["Two", "Yours"])
        XCTAssertEqual(browser.activeID, t[0].id, "nothing is brought to the front")
        XCTAssertFalse(browser.tabs.contains { $0.id == t[1].id })
        XCTAssertEqual(browser.archive.tabs.map(\.url.absoluteString), ["file:///fjord/two.html"])
        XCTAssertNotNil(browser.announcedUndo)

        XCTAssertTrue(browser.canUndoMove)
        browser.undoMove()
        XCTAssertEqual(state(browser), before, "all of it, in one step")
        XCTAssertTrue(browser.archive.tabs.isEmpty, "and out of the archive")
        XCTAssertEqual(browser.activeID, t[0].id)
        XCTAssertFalse(browser.canUndoMove)
    }

    func testTheLineTakesItBackUntilTheRowChanges() throws {
        let browser = makeBrowser(), t = browser.tabs
        browser.select(t[0])
        let before = state(browser)
        let handles = Dictionary(uniqueKeysWithValues: t.enumerated().map { ("p\($0.offset)", $0.element.id) })
        func arrange(_ request: [String: Any]) throws {
            let facts = handles.keys.map { ($0, AgentTabFacts()) }
            _ = browser.arrange(AgentPlanSettled(try AgentPlan(request), tabs: Dictionary(uniqueKeysWithValues: facts), groups: browser.tabGroups), handles: handles)
        }
        try arrange(["groups": [["name": "A", "tabs": ["p1", "p2"]]]])
        // A click somewhere: ⌘Z is somebody else's again, the line's isn't.
        Browser.lastMove = nil
        browser.undoAnnounced()
        XCTAssertEqual(state(browser), before)

        try arrange(["groups": [["name": "A", "tabs": ["p1", "p2"]]]])
        let last = try XCTUnwrap(browser.announcedUndo)
        browser.move(t[3], toGroup: browser.tabGroups[0].id)
        XCTAssertFalse(browser.canUndo(last), "the row has changed since")
        let after = state(browser)
        browser.undoAnnounced()
        XCTAssertEqual(state(browser), after)
    }

    /// Taken back, the archive is as it was: what the new ones pushed out
    /// too, unless somebody has taken from it since.
    func testTheArchiveIsPutBack() {
        let archive = Archive(file: "arrange-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: archive.file) }
        let page = URL(string: "https://fjord.example/a")!, other = URL(string: "https://fjord.example/b")!
        XCTAssertTrue(archive.add(page, title: "First", at: Date(timeIntervalSinceNow: -100)))
        let before = archive.tabs
        archive.add(other, title: "B")
        archive.add(page, title: "Again")
        let step = archive.step(since: before)
        archive.undo(step)
        XCTAssertEqual(archive.tabs, before)

        archive.add(page, title: "Again")
        let later = archive.step(since: before)
        archive.clear()
        archive.undo(later)
        XCTAssertTrue(archive.tabs.isEmpty, "cleared since: nothing comes back into it")
    }

    /// A plan is drawn whole, or ends halfway down a line: a card cut between
    /// two lines looks like all of it.
    func testALongPlanShowsThatThereIsMore() {
        let short: [CGFloat] = [22, 22, 22, 10, 22, 22, 20]
        XCTAssertEqual(AgentArrangeCard.height(short), short.reduce(14, +))
        for count in 16...40 {
            let lines = Array(repeating: [CGFloat](arrayLiteral: 22, 22, 10), count: count).flatMap { $0 }
            let tall = AgentArrangeCard.height(lines)
            XCTAssertLessThanOrEqual(tall, AgentArrangeCard.tallest)
            XCTAssertGreaterThan(tall, AgentArrangeCard.tallest - 45)
            var top: CGFloat = 7
            let cut = lines.contains { line in
                defer { top += line }
                return line == 22 && top + 11 == tall
            }
            XCTAssertTrue(cut, "\(count): \(tall)")
        }
    }

    // MARK: -

    /// The row as you see it: where each is, its group and its name.
    private func state(_ browser: Browser) -> [String] {
        let groups = Dictionary(uniqueKeysWithValues: browser.tabGroups.map { ($0.id, $0.name) })
        return browser.tabs.map { "\($0.address?.absoluteString ?? "")/\($0.groupID.flatMap { groups[$0] } ?? "")/\($0.name ?? "")" }
            + browser.tabGroups.map { "\($0.name)/\($0.colour ?? 0)/\($0.collapsed)" }
    }

    /// Six tabs on the web, asleep, and a blank one on no address.
    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.keepsHistory)
        restorePreferences = { (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.keepsHistory) = previous }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        (browser.prefs.defaultSidebar, browser.prefs.usesTabGroups) = (true, true)
        (browser.prefs.splitView, browser.prefs.keepsHistory) = (false, true)
        for word in ["one", "two", "three", "four", "five", "six", "seven"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let address = word == "seven" ? "about:blank#seven" : "file:///fjord/\(word).html"
            browser.tabs.last?.restore(url: URL(string: address)!, title: word)
        }
        return browser
    }
}
