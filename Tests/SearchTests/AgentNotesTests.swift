import XCTest
@testable import Search

/// Notes for a coding agent (AgentNotes): what an element is called, where
/// it is in the source, and what an agent is told of a note. Pointing and
/// handing over are in Tests/agent_notes.py.
@MainActor
final class AgentNotesTests: XCTestCase {
    func testAnElementIsCalledWhatYouWouldCallIt() {
        XCTAssertEqual(AgentNotes.title(role: "button", tag: "button", name: "Send"), "Button “Send”")
        XCTAssertEqual(AgentNotes.title(role: "generic", tag: "img", name: ""), "Picture")
        XCTAssertEqual(AgentNotes.title(role: "generic", tag: "div", name: " Two \n words "), "Box “Two words”")
        let long = AgentNotes.title(role: "heading", tag: "h1", name: String(repeating: "word ", count: 30))
        XCTAssertEqual(long.count, "Heading “”".count + 40)
        XCTAssertTrue(long.hasSuffix("…”"))
    }

    func testItsSourceIsTheFileAndTheLine() {
        XCTAssertEqual(AgentNotes.source(["source": ["file": "/Users/me/site/src/Hero.tsx", "line": 18]]), "Hero.tsx:18")
        XCTAssertEqual(AgentNotes.source(["source": ["file": "C:\\site\\Hero.vue"]]), "Hero.vue")
        XCTAssertEqual(AgentNotes.source(["source": ["framework": "react", "components": ["Hero", "Page"]]]), "Hero")
        XCTAssertNil(AgentNotes.source(["tag": "h1"]))
    }

    func testWhatAnAgentIsToldOfANote() {
        let pick = AgentPicks.Pick(id: 1, at: Date(), tab: UUID(), details: [
            "url": "https://example.com/a?b=1", "selector": "#buy", "text": String(repeating: "x", count: 900),
            "html": "<button>", "attributes": ["id": "buy"], "source": ["file": "Hero.tsx"],
        ], png: nil, snap: nil, index: nil)
        let note = AgentNotes.Note(id: 7, tab: pick.tab, text: "Bigger", title: "Button “Buy”", pick: pick, page: "")
        let told = AgentNotes.told([note])[0]
        XCTAssertEqual(told["n"] as? Int, 1, "numbered as they are on the page, not as they are kept")
        XCTAssertEqual(told["note"] as? String, "Bigger")
        XCTAssertEqual((told["text"] as? String)?.count, 200)
        XCTAssertNil(told["html"])
        XCTAssertEqual(told["url"] as? String, "https://example.com/a?b=1")
        XCTAssertTrue(AgentNotes.markdown([note]).hasPrefix("1. Bigger\n"))
    }
}
