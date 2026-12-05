import XCTest
@testable import Search

/// What an agent did, summed up from its steps once it is done: pages,
/// fields changed before → after (a secret only as bullets), what it
/// pressed; only steps that worked.
final class AgentSummaryTests: XCTestCase {
    private var steps = LabSteps()
    private var now: TimeInterval = 0

    @discardableResult
    private func step(_ verb: String, target: String = "", error: String? = nil,
                      located: ((inout LabSteps, Int) -> Void)? = nil) -> Int {
        now += 1
        let id = steps.begin(verb, target: target, tab: nil, at: now)
        located?(&steps, id)
        steps.end(id, error: error, at: now + 0.1)
        return id
    }

    func testPagesFieldsAndPresses() {
        step("open", target: "fjord.example/sign-in")
        step("type") { $0.located($1, role: "textbox", name: "Name", secret: false, typed: "Ada", before: "") }
        step("type") { $0.located($1, role: "textbox", name: "Name", secret: false, typed: "Ada Lovelace", before: "Ada") }
        step("type") { $0.located($1, role: "password", name: "Password", secret: true, typed: "hunter2", before: nil) }
        step("select") { $0.located($1, role: "combobox", name: "Plan", secret: false, typed: nil, before: "Free", chose: "Pro") }
        step("click") { $0.located($1, role: "button", name: "Save", secret: false, typed: nil) }
        step("click") { $0.located($1, role: "button", name: "Save", secret: false, typed: nil) }
        step("go", target: "fjord.example/done")
        step("go", target: "fjord.example/sign-in")

        let summary = AgentSummary(steps)
        XCTAssertEqual(summary.pages, ["fjord.example/sign-in", "fjord.example/done"])
        XCTAssertEqual(summary.fields, [
            .init(element: "textbox “Name”", before: "empty", after: "“Ada Lovelace”"),
            .init(element: "password “Password”", before: LabSteps.bullets, after: LabSteps.bullets),
            .init(element: "combobox “Plan”", before: "“Free”", after: "“Pro”"),
        ])
        XCTAssertEqual(summary.pressed, ["button “Save”"])
        let text = summary.text(client: "Claude Code")
        XCTAssertFalse(text.contains("hunter2"))
        XCTAssertTrue(text.hasPrefix("Claude Code, done:\nPages (2):"))
        XCTAssertTrue(text.contains("- textbox “Name”: empty → “Ada Lovelace”"))
    }

    func testFailedStepsAndUnchangedFieldsLeftOut() {
        step("click", error: "stale") { $0.located($1, role: "button", name: "Delete", secret: false, typed: nil) }
        step("open", target: "nowhere.example", error: "blocked")
        step("type") { $0.located($1, role: "textbox", name: "City", secret: false, typed: "Oslo", before: "Oslo") }
        let summary = AgentSummary(steps)
        XCTAssertTrue(summary.isEmpty)
        XCTAssertEqual(summary.text(client: "Agent"), "Agent, done:\nNothing changed.")
    }

    func testAppendedTextIsWhatTheFieldHolds() {
        step("type") {
            $0.located($1, role: "textbox", name: "Note", secret: false, typed: " more", before: "Some", appended: true)
        }
        XCTAssertEqual(AgentSummary(steps).fields.first?.after, "“Some more”")
    }
}
