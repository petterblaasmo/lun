import XCTest
@testable import Search

/// Agents' kept profiles (AgentProfiles): what a name may be, and Keep
/// Open's store kept once as the profile "Lab".
@MainActor
final class AgentProfilesTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var kept: Data?

    override func setUp() async throws {
        try await super.setUp()
        kept = try? Data(contentsOf: AgentProfiles.file)
    }

    override func tearDown() async throws {
        if let kept { try? kept.write(to: AgentProfiles.file) } else { try? FileManager.default.removeItem(at: AgentProfiles.file) }
        Store.settings.removeObject(forKey: AgentProfiles.keepOpenKey)
        try await super.tearDown()
    }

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

    /// Keep Open turned on once (on or off now): its store becomes "Lab",
    /// as it is, and only once.
    func testKeepOpensStoreBecomesTheLabProfileOnce() throws {
        try? FileManager.default.removeItem(at: AgentProfiles.file)
        Store.settings.set(false, forKey: AgentProfiles.keepOpenKey)
        let profiles = AgentProfiles()
        let lab = try XCTUnwrap(profiles.named("Lab"))
        XCTAssertEqual(lab.id, AgentProfiles.keepOpenStoreID, "the same store, so its sign-ins stay")
        XCTAssertNil(Store.settings.object(forKey: AgentProfiles.keepOpenKey), "the switch forgotten")
        let again = AgentProfiles()
        XCTAssertEqual(again.profiles.map(\.name), ["Lab"], "kept, and not made twice")
    }

    func testNoKeepOpenNoLab() {
        try? FileManager.default.removeItem(at: AgentProfiles.file)
        XCTAssertTrue(AgentProfiles().profiles.isEmpty)
    }

    func testLabTakenTheNextName() throws {
        try? FileManager.default.removeItem(at: AgentProfiles.file)
        let first = AgentProfiles()
        _ = try first.store(named: "lab", client: "Codex")
        Store.settings.set(true, forKey: AgentProfiles.keepOpenKey)
        let profiles = AgentProfiles()
        XCTAssertEqual(profiles.profiles.map(\.name), ["lab", "Lab 2"])
    }
}
