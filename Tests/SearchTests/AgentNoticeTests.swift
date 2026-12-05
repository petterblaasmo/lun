import XCTest
@testable import Search

/// What an agent's notification says once it is done by itself.
@MainActor
final class AgentNoticeTests: XCTestCase {
    private func steps(_ make: (inout LabSteps) -> Void) -> LabSteps {
        var steps = LabSteps()
        make(&steps)
        return steps
    }

    private func done(_ steps: inout LabSteps, _ verb: String, target: String = "",
                      located: ((inout LabSteps, Int) -> Void)? = nil) {
        let id = steps.begin(verb, target: target, tab: nil, at: 0)
        located?(&steps, id)
        steps.end(id, error: nil, at: 0.1)
    }

    func testSaysWhatItDidAndWhatItLeft() {
        let all = steps { steps in
            done(&steps, "open", target: "fjord.example")
            done(&steps, "go", target: "fjord.example/done")
            done(&steps, "type") { $0.located($1, role: "textbox", name: "Name", secret: false, typed: "Ada", before: "") }
            done(&steps, "click") { $0.located($1, role: "button", name: "Save", secret: false, typed: nil) }
        }
        XCTAssertEqual(AgentNotice.done(AgentSummary(all), left: 2),
                       "Went to 2 pages, changed 1 field, pressed 1 thing. 2 tabs left open.")
    }

    func testNothingDone() {
        XCTAssertEqual(AgentNotice.done(AgentSummary(LabSteps()), left: 0), "It changed nothing.")
        XCTAssertEqual(AgentNotice.done(AgentSummary(LabSteps()), left: 1), "It changed nothing. 1 tab left open.")
    }
}
