import XCTest
@testable import Search

/// When an agent needs you (AgentNeeds): one need however often it is said,
/// its notification replaced rather than stacked, taken back once resolved,
/// and the Dock's count. A test run posts nothing; it keeps what it would
/// have posted and taken back.
@MainActor
final class AgentNoticeTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        AgentNeeds.shared.resetForTest()
    }

    override func tearDown() async throws {
        AgentNeeds.shared.resetForTest()
        try await super.tearDown()
    }

    private var said: [[String: String]] { SiteNotifications.shared.recorded.filter { $0["kind"] == AgentNeeds.kind } }

    func testSaidOnceAndCounted() {
        let needs = AgentNeeds.shared
        let agent = UUID(), tab = UUID()
        let before = said.count
        needs.raise(agent, client: "Claude Code", .consent, text: "Answer it in Lun’s window.")
        needs.raise(agent, client: "Claude Code", tab: tab, .page, text: "Sign in for me, please")
        XCTAssertEqual(needs.all.count, 2)
        XCTAssertEqual(needs.state["badge"] as? String, "2")
        let new = Array(said.dropFirst(before))
        XCTAssertEqual(new.map { $0["title"] }, ["Claude Code wants to use Lun", "Claude Code needs you"])
        XCTAssertEqual(new.last?["body"], "Sign in for me, please")
        XCTAssertEqual(new.last?["tab"], tab.uuidString)

        // Asked again the same way: still one need, and nothing said again.
        needs.raise(agent, client: "Claude Code", tab: tab, .page, text: "Sign in for me, please")
        XCTAssertEqual(needs.all.count, 2)
        XCTAssertEqual(said.count, before + 2)
    }

    func testSaidAgainReplacesNotStacks() {
        let needs = AgentNeeds.shared
        let agent = UUID(), tab = UUID()
        let before = said.count
        needs.raise(agent, client: "Codex", tab: tab, .page, text: "Sign in")
        needs.raise(agent, client: "Codex", tab: tab, .page, text: "Solve the puzzle")
        let new = Array(said.dropFirst(before))
        XCTAssertEqual(needs.all.count, 1)
        XCTAssertEqual(new.count, 2)
        XCTAssertEqual(new[0]["id"], new[1]["id"], "the same notification, replaced")
        XCTAssertEqual(new[1]["body"], "Solve the puzzle")
    }

    func testResolvedIsTakenBackAndUncounted() {
        let needs = AgentNeeds.shared
        let agent = UUID(), other = UUID(), tab = UUID()
        let withdrawn = SiteNotifications.shared.withdrawn.count
        needs.raise(agent, client: "Claude Code", tab: tab, .submit, text: "button “Send” on fjord.example")
        needs.raise(agent, client: "Claude Code", tab: tab, .page, text: "Take over")
        needs.raise(other, client: "Codex", .consent, text: "Answer it in Lun’s window.")
        XCTAssertEqual(needs.state["badge"] as? String, "3")

        needs.resolve(page: tab)
        XCTAssertEqual(needs.all.map(\.kind), [.submit, .consent])
        XCTAssertEqual(SiteNotifications.shared.withdrawn.dropFirst(withdrawn).map { $0 },
                       [AgentNeeds.identifier("\(agent.uuidString)|\(tab.uuidString)|page")])
        XCTAssertEqual(needs.state["badge"] as? String, "2")

        needs.resolve(agent)
        XCTAssertEqual(needs.all.map(\.client), ["Codex"])
        needs.resolve(other, .consent)
        XCTAssertTrue(needs.all.isEmpty)
        XCTAssertEqual(needs.state["badge"] as? String, "", "no count once nothing is asked")
        XCTAssertEqual(SiteNotifications.shared.withdrawn.count, withdrawn + 3)
    }

    func testNoDoneNotification() {
        let needs = AgentNeeds.shared
        let agent = UUID()
        needs.raise(agent, client: "Claude Code", .consent, text: "Answer it in Lun’s window.")
        let before = said.count
        needs.resolve(agent)
        XCTAssertEqual(said.count, before, "resolved, nothing new is said")
    }
}
