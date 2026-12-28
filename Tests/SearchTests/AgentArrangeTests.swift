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

    /// The tabs named, and what each group holds: in the order of their
    /// numbers, unless said.
    private func scene(_ facts: [String: AgentTabFacts], groups: [TabGroup]? = nil, rows: [UUID: [String]] = [:]) -> AgentTabScene {
        var scene = AgentTabScene(tabs: facts, groups: groups ?? there)
        for group in scene.groups {
            scene.rows[group.id] = rows[group.id] ?? facts.filter { $0.value.group == group.id }.keys.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        }
        return scene
    }

    private func settled(_ request: [String: Any], _ facts: [String: AgentTabFacts], rows: [UUID: [String]] = [:]) throws -> AgentPlanSettled {
        AgentPlanSettled(try AgentPlan(request), in: scene(facts, rows: rows))
    }

    private func group(_ name: String, asked: String? = nil, id: UUID? = nil, colour: Int? = nil, _ tabs: [String],
                       order: [String]? = nil, reordered: Bool = false) -> AgentPlanSettled.Group {
        .init(asked: asked ?? name, id: id, name: name, colour: colour, tabs: tabs, order: order ?? tabs, reordered: reordered)
    }

    func testWhatIsLeftAloneIsNamedWithWhy() throws {
        let facts: [String: AgentTabFacts] = ["p1": .init(stays: "in front"), "p2": .init(stays: "pinned"), "p3": .init(),
                                              "p4": .init(keeps: "the archive can't keep this page")]
        let work = try settled(["groups": [["name": "New", "tabs": ["p1", "p3", "p9"]]], "rename": [["page": "p2", "name": "Mail"], ["page": "p4", "name": "Map"]],
                                "archive": [String]()], facts)
        XCTAssertEqual(work.groups, [group("New", ["p3"])])
        XCTAssertEqual(work.rename.map(\.page), ["p4"], "one the archive can't take may still be renamed")
        XCTAssertEqual(work.left, [.init(page: "p1", why: "in front", inUse: true), .init(page: "p9", why: AgentPlanSettled.unknown), .init(page: "p2", why: "pinned")])

        let away = try settled(["archive": ["p3", "p4"]], facts)
        XCTAssertEqual(away.archive, ["p3"])
        XCTAssertEqual(away.left, [.init(page: "p4", why: "the archive can't keep this page")])
    }

    func testAGroupAlreadyThereIsAddedTo() throws {
        let facts: [String: AgentTabFacts] = ["p1": .init(group: work), "p2": .init(), "p3": .init(group: trips)]
        let plan = try settled(["groups": [["name": "work", "tabs": ["p1", "p2", "p3"]]]], facts)
        XCTAssertEqual(plan.groups, [group("Work", asked: "work", id: work, ["p2", "p3"], order: ["p1", "p2", "p3"])], "by your own name for it, its colour kept")
        XCTAssertTrue(plan.left.isEmpty)
        // A colour alone, for one that has its tabs already.
        XCTAssertEqual(try settled(["groups": [["name": "Work", "colour": "red", "tabs": ["p1"]]]], facts).groups,
                       [group("Work", id: work, colour: 4, [], order: ["p1"])])
        XCTAssertTrue(try settled(["groups": [["name": "Work", "colour": "green", "tabs": ["p1"]]]], facts).isEmpty)
    }

    /// The tabs a plan lists stand in its order, after the group's others.
    func testAGroupAlreadyThereIsPutInOrder() throws {
        var facts: [String: AgentTabFacts] = [:]
        for page in ["p1", "p2", "p3", "p4"] { facts[page] = .init(group: work) }
        facts["p5"] = .init()
        func order(_ tabs: [String], _ facts: [String: AgentTabFacts], row: [String]? = nil) throws -> [AgentPlanSettled.Group] {
            try settled(["groups": [["name": "Work", "tabs": tabs]]], facts, rows: row.map { [work: $0] } ?? [:]).groups
        }
        XCTAssertEqual(try order(["p3", "p1"], facts), [group("Work", id: work, [], order: ["p3", "p1"], reordered: true)], "an order alone is a plan")
        XCTAssertEqual(try order(["p3", "p1"], facts, row: ["p2", "p4", "p3", "p1"]), [], "so already")
        XCTAssertEqual(try order(["p1", "p2", "p3", "p4"], facts), [])
        XCTAssertEqual(try order(["p4", "p5", "p1"], facts), [group("Work", id: work, ["p5"], order: ["p4", "p5", "p1"], reordered: true)])
        XCTAssertEqual(try order(["p5", "p4"], facts), [group("Work", id: work, ["p5"], order: ["p5", "p4"])], "no tab of yours in it changes places")
        // One in front keeps its place, and so is one of the others.
        facts["p1"]?.stays = "in front"
        XCTAssertEqual(try order(["p4", "p1", "p2"], facts), [group("Work", id: work, [], order: ["p4", "p2"], reordered: true)])
        // A split's pages stay side by side, in their own order.
        facts["p3"]?.split = ["p3", "p4"]
        facts["p4"]?.split = ["p3", "p4"]
        XCTAssertEqual(try order(["p4", "p3", "p2"], facts), [group("Work", id: work, [], order: ["p3", "p4", "p2"], reordered: true)])

        let same = try settled(["groups": [["name": "Work", "tabs": ["p2", "p3"]]]], ["p2": .init(group: work), "p3": .init(group: work)])
        XCTAssertTrue(same.refusal().message.contains("that way already"), same.refusal().message)
    }

    func testASplitGoesWholeOrNotAtAll() throws {
        let both = ["p1", "p2"]
        let pair: [String: AgentTabFacts] = ["p1": .init(split: both), "p2": .init(split: both), "p3": .init()]
        XCTAssertEqual(try settled(["groups": [["name": "A", "tabs": ["p2", "p1"]]]], pair).groups.first?.tabs, both, "side by side as they are")
        let half = try settled(["groups": [["name": "A", "tabs": ["p1", "p3"]]]], pair)
        XCTAssertEqual(half.groups.first?.tabs, ["p3"])
        XCTAssertEqual(half.left, [.init(page: "p1", why: "in Split View with p2, which isn't going with it")])
        XCTAssertEqual(half.left.first?.brief, "in Split View", "the card knows no handles")
        let unnamed: [String: AgentTabFacts] = ["p1": .init(split: ["p1", UUID().uuidString])]
        XCTAssertEqual(try settled(["archive": ["p1"]], unnamed).left.first?.why, "in Split View with another tab, which isn't going with it")
        let front: [String: AgentTabFacts] = ["p1": .init(split: both), "p2": .init(stays: "something in it is filled in", split: both)]
        let none = try settled(["archive": ["p1", "p2"]], front)
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(none.left.map(\.page), ["p1", "p2"])
        // A new name says nothing of where it stands.
        XCTAssertEqual(try settled(["rename": [["page": "p1", "name": "One"]]], pair).rename.count, 1)
    }

    /// The card follows the tabs: the whole plan held against them again.
    func testAPlanFollowsTheTabs() throws {
        let plan = try AgentPlan(["groups": [["name": "Garden", "tabs": ["p1", "p2"]], ["name": "Work", "colour": "red", "tabs": ["p3"]]], "archive": ["p4"]])
        let facts: [String: AgentTabFacts] = ["p1": .init(), "p2": .init(), "p3": .init(), "p4": .init(stays: "in front")]
        XCTAssertEqual(AgentPlanSettled(plan, in: scene(facts)).groups, [group("Garden", ["p1", "p2"]), group("Work", id: work, colour: 4, ["p3"])])
        // The tab in front left again: it may go after all.
        var later = facts
        later["p4"] = .init()
        XCTAssertEqual(AgentPlanSettled(plan, in: scene(later)).archive, ["p4"])

        // You have made a group by that name meanwhile, in a colour of its
        // own: the tabs go into yours, and it keeps its colour.
        let garden = UUID(), yours = there + [TabGroup(id: garden, name: "garden", collapsed: false, colour: 5)]
        XCTAssertEqual(AgentPlanSettled(plan, in: scene(facts, groups: yours)).groups.first, group("garden", asked: "Garden", id: garden, ["p1", "p2"]))
        // One that was there has got another name: it is still that one.
        let renamed = [TabGroup(id: work, name: "Studio", collapsed: false, colour: 2)]
        XCTAssertEqual(AgentPlanSettled(plan, in: scene(facts, groups: renamed), known: ["Work": work]).groups.last,
                       group("Studio", asked: "Work", id: work, colour: 4, ["p3"]))
        XCTAssertNil(AgentPlanSettled(plan, in: scene(facts, groups: []), known: ["Work": work]).groups.last?.id, "and gone, it is made")
        // Put there by hand already.
        later["p1"] = .init(group: garden)
        later["p2"] = .init(group: garden)
        XCTAssertEqual(AgentPlanSettled(plan, in: scene(later, groups: yours)).groups.map(\.name), ["Work"])
    }

    /// Looked at again as you say yes: less may be left of it, never more
    /// than you were shown.
    func testAYesIsOnlyToWhatWasShown() throws {
        let first: [String: AgentTabFacts] = ["p1": .init(stays: "in front"), "p2": .init(), "p3": .init(), "p4": .init(group: work)]
        let shown = try settled(["groups": [["name": "Work", "colour": "red", "tabs": ["p1", "p2", "p4"]]], "archive": ["p3"]], first)
        XCTAssertEqual(shown.groups, [group("Work", id: work, colour: 4, ["p2"], order: ["p2", "p4"])])
        // The one in front let go of, one in the group taken out of it, and
        // the one to archive come to instead.
        let later: [String: AgentTabFacts] = ["p1": .init(), "p2": .init(), "p3": .init(stays: "in front"), "p4": .init()]
        let now = shown.held(in: scene(later))
        XCTAssertEqual(now.groups, [group("Work", id: work, colour: 4, ["p2"])])
        XCTAssertEqual(now.archive, [])
        XCTAssertEqual(now.left.map(\.page), ["p1", "p3"], "both looks' reasons")
        // Its group gone meanwhile: made again, by the name shown.
        XCTAssertEqual(shown.held(in: scene(later, groups: [])).groups, [group("Work", colour: 4, ["p2"])])
        // Tabs of yours in it in another order now: no new order was shown.
        var moved = first
        moved["p5"] = .init(group: work)
        let row = shown.held(in: scene(moved, rows: [work: ["p4", "p5"]])).groups
        XCTAssertEqual(row, [group("Work", id: work, colour: 4, ["p2"])])
        // Nothing left of it.
        XCTAssertTrue(shown.held(in: scene([:])).isEmpty)
    }

    func testNothingLeftSaysWhy() throws {
        let none = try settled(["archive": ["p1", "p2"]], ["p1": .init(stays: "in front")])
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(none.refusal().code, "nothing_to_arrange")
        XCTAssertTrue(none.refusal().message.contains("p1: in front"), none.refusal().message)
        XCTAssertTrue(none.refusal().hint.contains("wasn't asked"))
        XCTAssertTrue(none.refusal(.shown).message.contains("aren't asked any more"), none.refusal(.shown).message)
        XCTAssertTrue(none.refusal(.answered).message.contains("said yes"), none.refusal(.answered).message)
        let same = try settled(["rename": [["page": "p1", "name": "Mail"]]], ["p1": .init(name: "Mail")])
        XCTAssertTrue(same.isEmpty)
        XCTAssertTrue(same.refusal().message.contains("that way already"), same.refusal().message)
        let many = try settled(["archive": (1...30).map { "p\($0)" }], [:])
        XCTAssertTrue(many.refusal().message.contains("and 20 more"), many.refusal().message)

        // The line for you says "in use" only when that is why.
        XCTAssertEqual(none.nothing, "Nothing arranged: those tabs are in use")
        XCTAssertEqual(many.nothing, "Nothing arranged: those tabs are gone")
        XCTAssertEqual(same.nothing, "Nothing to arrange: your tabs are that way already")
        XCTAssertEqual(try settled(["archive": ["p1"]], ["p1": .init(stays: "pinned")]).nothing, "Nothing arranged: those tabs stay where they are")
    }

    /// What PageDrafts has heard typed, against what the page has in it.
    func testWordsTypedToSearchAreNothingToLose() {
        XCTAssertTrue(AgentDrafts.held(drafts: false, .filled))
        XCTAssertTrue(AgentDrafts.held(drafts: true, .nothing), "words this can't see")
        XCTAssertFalse(AgentDrafts.held(drafts: true, .searched))
        XCTAssertFalse(AgentDrafts.held(drafts: false, .nothing))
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
        XCTAssertEqual(arrange.stays(t[3], agent, browser, typed: [t[3].id: "something in it is filled in"]), "something in it is filled in")
        XCTAssertNil(browser.notArchived(t[4]))
        XCTAssertNotNil(browser.notArchived(t[6]), "a page with no address on the web isn't kept, so it isn't closed")
    }

    /// `request` put to the tabs as they are, and carried out. p0 is the
    /// first of `tabs`.
    @discardableResult
    private func arrange(_ request: [String: Any], _ tabs: [Tab], in browser: Browser) throws -> [String: Any] {
        let (work, handles) = try held(request, tabs, in: browser)
        return browser.arrange(work, handles: handles)
    }

    private func held(_ request: [String: Any], _ tabs: [Tab], in browser: Browser) throws -> (AgentPlanSettled, [String: Tab.ID]) {
        let names = Dictionary(uniqueKeysWithValues: tabs.enumerated().map { ($0.element.id, "p\($0.offset)") })
        let facts = tabs.map { (names[$0.id]!, AgentTabFacts(group: browser.group(of: $0), name: $0.name)) }
        var rows: [UUID: [String]] = [:]
        for group in browser.tabGroups { rows[group.id] = browser.tabs(in: group.id).map { names[$0.id] ?? $0.id.uuidString } }
        let scene = AgentTabScene(tabs: Dictionary(uniqueKeysWithValues: facts), groups: browser.tabGroups, rows: rows)
        return (AgentPlanSettled(try AgentPlan(request), in: scene), Dictionary(uniqueKeysWithValues: names.map { ($0.value, $0.key) }))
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
        let request: [String: Any] = ["groups": [["name": "Trip", "colour": "orange", "tabs": ["p3", "p2"]], ["name": "old", "tabs": ["p4"]]],
                                      "rename": [["page": "p2", "name": "Two"], ["page": "p5", "name": "Yours"]], "archive": ["p1"]]
        let (work, handles) = try held(request, t, in: browser)
        XCTAssertTrue(browser.groupsEmptied(by: work, handles: handles).isEmpty, "Old gets one as it loses one")
        let (alone, _) = try held(["archive": ["p1"]], t, in: browser)
        XCTAssertEqual(browser.groupsEmptied(by: alone, handles: handles).map(\.name), ["Old"])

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
        XCTAssertTrue(browser.announcesPlan)
        XCTAssertFalse(browser.canUndoMove || browser.canUndoClose, "⌘Z is the plan's")

        XCTAssertTrue(browser.canUndoPlan)
        browser.undoPlan()
        XCTAssertEqual(state(browser), before, "all of it, in one step")
        XCTAssertTrue(browser.archive.tabs.isEmpty, "and out of the archive")
        XCTAssertEqual(browser.activeID, t[0].id)
        XCTAssertFalse(browser.canUndoPlan)
    }

    func testANewOrderIsAPlanOfItsOwn() throws {
        let browser = makeBrowser(), t = browser.tabs
        browser.select(t[0])
        try arrange(["groups": [["name": "A", "tabs": ["p1", "p2", "p3", "p4"]]]], t, in: browser)
        let before = state(browser), group = browser.tabGroups[0].id
        try arrange(["groups": [["name": "A", "tabs": ["p3", "p5", "p1"]]]], t, in: browser)
        XCTAssertEqual(browser.tabs(in: group).map(\.id), [2, 4, 3, 5, 1].map { t[$0].id }, "the others first, in their own order")
        browser.undoPlan()
        XCTAssertEqual(state(browser), before)
        XCTAssertTrue(try held(["groups": [["name": "A", "tabs": ["p3", "p4"]]]], t, in: browser).0.isEmpty, "so already")
    }

    /// What you do with other tabs meanwhile stays done, and what you put
    /// somewhere else yourself is never moved again.
    func testAPlanIsTakenBackAfterOtherThings() throws {
        let browser = makeBrowser(), t = browser.tabs
        browser.select(t[0])
        let before = state(browser)
        let request: [String: Any] = ["groups": [["name": "A", "tabs": ["p3", "p1", "p2"]]], "rename": [["page": "p4", "name": "Four"]]]
        try arrange(request, t, in: browser)
        // A click somewhere: ⌘Z after a close or a move would be gone.
        (Browser.lastMove, Browser.lastClose, Browser.planJustDone) = (nil, nil, false)
        browser.select(t[5])
        XCTAssertTrue(browser.canUndoPlan)
        browser.undoAnnounced()
        XCTAssertEqual(state(browser), before)

        // One opened, one closed, one renamed.
        browser.select(t[0])
        try arrange(request, t, in: browser)
        browser.newTab()
        browser.tabs.last?.restore(url: URL(string: "file:///fjord/new.html")!, title: "new")
        browser.close(t[5])
        t[4].name = "Mine"
        XCTAssertTrue(browser.canUndoPlan)
        browser.undoPlan()
        XCTAssertTrue(browser.tabGroups.isEmpty)
        XCTAssertEqual(browser.tabs.compactMap { $0.address?.isFileURL == true ? $0.address?.lastPathComponent : nil },
                       ["one.html", "two.html", "three.html", "four.html", "five.html", "new.html"])
        XCTAssertEqual(t[4].name, "Mine", "your name for it")

        // One moved: yours is the later one.
        try arrange(["groups": [["name": "A", "tabs": ["p1", "p2"]]]], t, in: browser)
        browser.move(t[3], toGroup: GroupDropTarget(group: browser.tabGroups[0].id))
        XCTAssertFalse(browser.canUndoPlan, "the row has changed since")
        let after = state(browser)
        browser.undoAnnounced()
        browser.undoPlan()
        XCTAssertEqual(state(browser), after)
        browser.undoMove()
        XCTAssertTrue(browser.canUndoPlan, "and with that taken back, the plan can be too")

        let old = try XCTUnwrap(browser.lastPlan)
        browser.lastPlan = PlanUndo(space: old.space, before: old.before, after: old.after, batch: nil, away: [], archive: nil,
                                    at: Date(timeIntervalSinceNow: -PlanUndo.kept - 1))
        XCTAssertFalse(browser.canUndoPlan, "not for ever")
    }

    /// The closed tabs Lun remembers are the last dozen: a plan's come back
    /// with its undo however many they were, and whatever closed after them.
    func testFortyArchivedTabsComeBack() throws {
        let browser = makeBrowser(more: 53), t = browser.tabs
        browser.archive.clear()
        browser.select(t[0])
        try arrange(["groups": [["name": "Odd", "tabs": stride(from: 11, to: 41, by: 2).map { "p\($0)" }]]], t, in: browser)
        let before = state(browser), going = (1...41).filter { $0 != 6 }
        try arrange(["archive": going.map { "p\($0)" }], t, in: browser)
        XCTAssertEqual(browser.archive.tabs.count, 40)
        XCTAssertTrue(browser.tabGroups.isEmpty)
        let batch = try XCTUnwrap(browser.lastPlan?.batch)
        for tab in t.suffix(13) { browser.close(tab) }
        XCTAssertFalse(browser.ghosts.contains { $0.batch == batch }, "no longer among the closed tabs")
        XCTAssertTrue(browser.canUndoPlan)
        browser.undoPlan()
        let closed = Set(t.suffix(13).compactMap { $0.address?.absoluteString })
        XCTAssertEqual(state(browser), before.filter { line in !closed.contains { line.hasPrefix($0) } }, "each at its place, in its group")
        XCTAssertEqual(Set(browser.archive.tabs.map(\.url.absoluteString)), closed, "the plan's are out of the archive, yours stay in it")
        XCTAssertTrue(browser.archive.tabs.allSatisfy { $0.closer == .you })
    }

    /// ⇧⌘T brings the archived ones back first: the plan's undo knows them.
    func testATabBroughtBackIsTheOneItWas() throws {
        let browser = makeBrowser(), t = browser.tabs
        browser.archive.clear()
        browser.select(t[0])
        let before = state(browser)
        try arrange(["groups": [["name": "A", "tabs": ["p4", "p5"]]], "archive": ["p2", "p1"]], t, in: browser)
        browser.reopen()
        XCTAssertEqual(browser.tabs.count, t.count)
        XCTAssertTrue(browser.canUndoPlan)
        browser.undoPlan()
        XCTAssertEqual(state(browser), before)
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

    /// The title tells you which tab it is about, so a long name by an agent
    /// never takes its room.
    func testANewNameLeavesRoomForTheTitle() {
        func widths(_ title: CGFloat, _ name: CGFloat) -> [CGFloat] {
            let widths = NewName.widths(title: title, name: name, in: 300)
            return [widths.title, widths.name]
        }
        XCTAssertEqual(widths(100, 150), [100, 150], "both whole")
        XCTAssertEqual(widths(500, 90), [210, 90], "a short name is whole")
        XCTAssertEqual(widths(500, 400), [156, 144])
        XCTAssertEqual(widths(60, 400), [60, 240])
        XCTAssertEqual(NewName.widths(title: 50, name: 50, in: 0).name, 0)
    }

    func testWhatIsDoneWithAGroupIsSaid() {
        XCTAssertEqual(AgentArrangeCard.what(group("A", ["p1"])), "New group")
        XCTAssertEqual(AgentArrangeCard.what(group("A", id: work, ["p1"])), "Your group")
        XCTAssertEqual(AgentArrangeCard.what(group("A", id: work, colour: 1, ["p1"])), "Your group, new colour")
        XCTAssertEqual(AgentArrangeCard.what(group("A", id: work, [], order: ["p1"], reordered: true)), "New order")
        XCTAssertEqual(AgentArrangeCard.what(group("A", id: work, colour: 1, [], order: ["p1"], reordered: true)), "New colour and order")
    }

    // MARK: -

    /// The row as you see it: where each is, its group and its name.
    private func state(_ browser: Browser) -> [String] {
        let groups = Dictionary(uniqueKeysWithValues: browser.tabGroups.map { ($0.id, $0.name) })
        return browser.tabs.map { "\($0.address?.absoluteString ?? "")/\($0.groupID.flatMap { groups[$0] } ?? "")/\($0.name ?? "")" }
            + browser.tabGroups.map { "\($0.name)/\($0.colour ?? 0)/\($0.collapsed)" }
    }

    /// Six tabs on the web, asleep, and a blank one on no address; then
    /// `more` like the first ones.
    private func makeBrowser(more: Int = 0) -> Browser {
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
        for number in 0..<more {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "file:///fjord/more-\(number)-.html")!, title: "more \(number)")
        }
        return browser
    }
}
