import AppKit
import XCTest
@testable import Search

/// Profiles in one window with real browser windows (made see-through by
/// NoWindows): the other profile's window, made at the window's size
/// earlier, comes in at the frame the window has now, after it was made
/// larger, not at its own older size (#471).
@MainActor
final class ProfileSwapFrameRealTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    private var opened: [Browser] = []

    override func tearDown() {
        for browser in opened.reversed() where Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
        opened = []
        super.tearDown()
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    func testAProfilesWindowComesInAtTheFrameOfTheOneItReplaces() throws {
        _ = NSApplication.shared
        let profile = Profiles.shared.add(named: "Frame")
        addTeardownBlock { Profiles.shared.delete(profile.id) }
        let prefs = Shared.prefs
        let (oneWindow, spaces) = (prefs.profilesInOneWindow, prefs.usesSpaces)
        addTeardownBlock { (prefs.profilesInOneWindow, prefs.usesSpaces) = (oneWindow, spaces) }
        prefs.profilesInOneWindow = true
        prefs.usesSpaces = true
        let first = Browser(record: WindowRecord(space: Space.firstID))
        Browsers.open(first, frame: NSRect(x: 40, y: 40, width: 1180, height: 780))
        opened.append(first)
        let next = Browsers.sibling(of: first, in: profile.id, at: profile.home)
        opened.append(next)
        spin(0.3)
        let old = try XCTUnwrap(first.window), window = try XCTUnwrap(next.window)
        // Made larger, as by the green button, then the other profile chosen.
        let large = old.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 1000)
        old.setFrame(large, display: true)
        spin(0.3)
        XCTAssertEqual(old.frame, large)
        Browsers.join(profile: profile.id, from: first)
        XCTAssertEqual(window.frame, large, "in its place at once")
        spin(1.2)
        XCTAssertTrue(window.isVisible && !old.isVisible)
        XCTAssertEqual(window.frame, large, "and still there once it has come in")
        // And back: the first window comes in at the size it was left at.
        Browsers.join(profile: Profile.personalID, from: next)
        spin(1.2)
        XCTAssertEqual(old.frame, large)
    }
}
