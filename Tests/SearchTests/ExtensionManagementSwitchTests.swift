import XCTest
@testable import Search

/// chrome.management.setEnabled from an extension manager's popup (#1218):
/// what it may turn on or off, and what Chrome refuses.
@available(macOS 15.4, *)
@MainActor
final class ExtensionManagementSwitchTests: XCTestCase {
    private let installed = ["aaaa", "bbbb"]

    func testWithManagementItTurnsAnotherOnOrOff() throws {
        let off = try ExtensionShims.managementSwitch(["bbbb", false], granted: ["management"], installed: installed)
        XCTAssertEqual(off.id, "bbbb")
        XCTAssertFalse(off.on)
        let on = try ExtensionShims.managementSwitch(["bbbb", NSNumber(value: true)], granted: ["management"], installed: installed)
        XCTAssertTrue(on.on)
    }

    func testWithoutManagementItIsRefused() {
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["bbbb", false], granted: ["storage"], installed: installed))
    }

    func testOneNotInstalledIsNotFound() {
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["cccc", false], granted: ["management"], installed: installed)) {
            XCTAssertEqual($0.localizedDescription, "Failed to find extension with id cccc.")
        }
    }

    func testWithoutAStateItIsRefused() {
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["bbbb"], granted: ["management"], installed: installed))
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["bbbb", "no"], granted: ["management"], installed: installed))
    }
}
