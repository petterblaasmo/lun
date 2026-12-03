import XCTest
@testable import Search

/// Agents' kept profiles (AgentProfiles): what a name may be.
@MainActor
final class AgentProfilesTests: XCTestCase {
    func testAProfilesName() {
        XCTAssertEqual(AgentProfiles.valid("  work  "), "work")
        XCTAssertEqual(AgentProfiles.valid("staging-2 admin_user"), "staging-2 admin_user")
        XCTAssertEqual(AgentProfiles.valid("Jobb å"), "Jobb å", "letters of any language")
        XCTAssertNil(AgentProfiles.valid(""))
        XCTAssertNil(AgentProfiles.valid("   "))
        XCTAssertNil(AgentProfiles.valid("../etc"), "no path in a name")
        XCTAssertNil(AgentProfiles.valid("a/b"))
        XCTAssertNil(AgentProfiles.valid(String(repeating: "a", count: 41)))
        XCTAssertNotNil(AgentProfiles.valid(String(repeating: "a", count: 40)))
    }
}
