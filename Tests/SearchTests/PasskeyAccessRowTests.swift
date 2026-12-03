import AuthenticationServices
import XCTest
@testable import Search

/// A sign-in field never asks macOS for passkey access, so on a Mac never
/// asked, Settings puts the question (#509): the row is there only until
/// macOS has an answer, and only where passkeys can work at all.
@MainActor
final class PasskeyAccessRowTests: XCTestCase {
    func testShownWhileMacOSHasNeverBeenAsked() {
        XCTAssertTrue(Passkeys.asksInSettings(possible: true, on: true, access: .notDetermined))
    }

    func testGoneOnceAnswered() {
        XCTAssertFalse(Passkeys.asksInSettings(possible: true, on: true, access: .authorized))
        XCTAssertFalse(Passkeys.asksInSettings(possible: true, on: true, access: .denied))
    }

    func testGoneWithPasskeysOffOrImpossible() {
        XCTAssertFalse(Passkeys.asksInSettings(possible: true, on: false, access: .notDetermined))
        XCTAssertFalse(Passkeys.asksInSettings(possible: false, on: true, access: .notDetermined))
    }
}
