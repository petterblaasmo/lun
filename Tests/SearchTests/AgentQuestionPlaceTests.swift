import XCTest
@testable import Search

/// The question says where an agent's tabs are listed: this window, its
/// space and its profile by name where there is a choice of them (#1105).
@MainActor
final class AgentQuestionPlaceTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testSpaceAndProfileNamed() {
        let text = AgentQuestion.detail(program: "Terminal", space: "Work", profile: "Client")
        XCTAssertTrue(text.hasPrefix("From Terminal on this Mac. It uses tabs of its own, listed in this window, in the “Work” space of the “Client” profile. It can sign in with your saved passwords, but never sees them"), text)
    }

    func testOnlyWhatThereIsAChoiceOf() {
        XCTAssertTrue(AgentQuestion.detail(program: "", space: "Work", profile: nil)
            .hasPrefix("It uses tabs of its own, listed in this window, in the “Work” space. "))
        XCTAssertTrue(AgentQuestion.detail(program: "", space: nil, profile: "Client")
            .hasPrefix("It uses tabs of its own, listed in this window, in the “Client” profile. "))
    }

    func testNoNamesStillSaysThisWindow() {
        let text = AgentQuestion.detail(program: "", space: nil, profile: "")
        XCTAssertTrue(text.hasPrefix("It uses tabs of its own, listed in this window. "), text)
    }
}
