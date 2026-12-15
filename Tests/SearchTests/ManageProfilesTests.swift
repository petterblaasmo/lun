import XCTest
@testable import Search

/// Rename… and Delete… for a profile live under Settings › Tabs & Spaces ›
/// Profiles: Find a setting finds them by those words, and the old section
/// name in an address opens that page.
@MainActor
final class ManageProfilesTests: XCTestCase {
    func testFoundByWhatYouDoToAProfile() {
        for words in ["delete profile", "rename profile", "remove profile", "manage profiles"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "profiles" }, words)
        }
    }

    func testProfilesAddressOpensTabsAndSpaces() {
        XCTAssertEqual(SettingsPanel.Page.named("profiles"), .tabs)
        XCTAssertEqual(SettingsIndex.item("profiles")?.page, .tabs)
    }
}
