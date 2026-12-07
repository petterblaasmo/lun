import XCTest
@testable import Search

/// Send to Agent and Copy for Agent (AgentPicks): what the page's own world
/// says of a source is taken as plain words and numbers only, and a pick as
/// text for any chat app.
@MainActor
final class AgentPicksTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testOnlyPlainWordsAndNumbersFromThePage() {
        let said: [String: Any] = ["framework": "react", "file": String(repeating: "a", count: 900), "line": 7,
                                   "column": true, "components": ["Card", 3, "Pricing"], "evil": ["x": 1]]
        let kept = AgentPicks.cleaned(said) ?? [:]
        XCTAssertEqual(kept["framework"] as? String, "react")
        XCTAssertEqual((kept["file"] as? String)?.count, 500)
        XCTAssertEqual(kept["line"] as? Int, 7)
        XCTAssertNil(kept["column"], "true is no column")
        XCTAssertEqual(kept["components"] as? [String], ["Card", "Pricing"])
        XCTAssertNil(kept["evil"])
        XCTAssertNil(AgentPicks.cleaned("a string"))
    }

    func testAPickAsTextForAnyChatApp() {
        let text = AgentPicks.markdown([
            "title": "Pricing", "url": "http://localhost:3000/pricing", "selector": "#team > h2",
            "playwright": #"page.getByRole("heading", { name: "Team", exact: true })"#,
            "source": ["framework": "react", "file": "src/Card.tsx", "line": 7, "components": ["Card", "Pricing"]],
            "box": ["x": 40, "y": 60, "width": 260, "height": 30], "text": "Team",
            "styles": ["display": "block", "font-size": "24px"], "parents": ["div#team.card", "main"],
            "html": "<h2>Team</h2>",
        ])
        XCTAssertTrue(text.hasPrefix("An element from Pricing (http://localhost:3000/pricing), picked in Lun:\n"), text)
        XCTAssertTrue(text.contains("- Selector: `#team > h2`"))
        XCTAssertTrue(text.contains("- Source: src/Card.tsx:7 (react: Card › Pricing)"), text)
        XCTAssertTrue(text.contains("- Box: 260×30 at 40,60 (CSS pixels on the page)"))
        XCTAssertTrue(text.contains("- Styles: display: block; font-size: 24px"))
        XCTAssertTrue(text.contains("- Inside: div#team.card < main"))
        XCTAssertTrue(text.hasSuffix("```html\n<h2>Team</h2>\n```\n"), text)
    }

    /// Send to <agent> reaches it only when it asks (get_selection): the
    /// outline says "Sent" only while a call of its is waiting.
    func testTheOutlineSaysWhenItArrives() throws {
        let browser = Browser(record: WindowRecord())
        let agents = AgentControl.shared
        agents.showForTest("Claude Code", in: browser)
        defer {
            agents.showForTest(nil)
            browser.closeAll()
        }
        let session = try XCTUnwrap(agents.session)
        let picks = AgentPicks.shared
        XCTAssertEqual(picks.sentLabel(session), "Claude Code gets it next time it asks")
        picks.listen(session.id)
        picks.listen(session.id)
        picks.stopListening(session.id)
        XCTAssertEqual(picks.sentLabel(session), "Sent to Claude Code", "one call still waiting")
        picks.stopListening(session.id)
        XCTAssertEqual(picks.sentLabel(session), "Claude Code gets it next time it asks")
        picks.listen(session.id)
        picks.forget(session.id)
        XCTAssertEqual(picks.sentLabel(session), "Claude Code gets it next time it asks", "gone with the connection")
    }
}
