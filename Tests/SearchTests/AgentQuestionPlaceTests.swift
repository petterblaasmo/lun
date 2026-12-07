import XCTest
@testable import Search

/// The question says where an agent will work: this window, its space and
/// its profile by name where there is a choice of them (#1105).
@MainActor
final class AgentQuestionPlaceTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testSpaceAndProfileNamed() {
        let text = AgentQuestion.detail(program: "Terminal", space: "Work", profile: "Client")
        XCTAssertTrue(text.hasPrefix("From Terminal on this Mac. It works in this window, in the “Work” space of the “Client” profile, in tabs of its own while you watch"), text)
    }

    func testOnlyWhatThereIsAChoiceOf() {
        XCTAssertTrue(AgentQuestion.detail(program: "", space: "Work", profile: nil)
            .hasPrefix("It works in this window, in the “Work” space, in tabs"))
        XCTAssertTrue(AgentQuestion.detail(program: "", space: nil, profile: "Client")
            .hasPrefix("It works in this window, in the “Client” profile, in tabs"))
    }

    func testNoNamesStillSaysThisWindow() {
        let text = AgentQuestion.detail(program: "", space: nil, profile: "")
        XCTAssertTrue(text.hasPrefix("It works in this window, in tabs of its own"), text)
    }
}
