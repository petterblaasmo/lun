import AppKit
import WebKit
import XCTest
@testable import Search

/// Back to tab in Google Meet's mini window (MeetPiP.swift): a button in the
/// panel's title bar that brings the call's tab forward and closes the
/// panel. The panel is made but never shown in a test run.
@MainActor
final class MeetPiPTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func window(for call: Search.Tab, in browser: Browser, auto: Bool) -> MeetPiPWindow {
        MeetPiPWindow(opener: call, browser: browser, configuration: WKWebViewConfiguration(),
                      size: NSSize(width: 320, height: 240), host: "meet.google.com", auto: auto)
    }

    func testBackToTabSitsAtTheRightOfTheTitleBar() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        defer {
            MeetPiPWindow.all.forEach { $0.close() }
            browser.closeAll()
        }
        let call = Search.Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.showRow([call], active: call.id)
        let pip = window(for: call, in: browser, auto: false)
        defer { pip.close() }

        XCTAssertFalse(pip.panel.isVisible, "never on screen in a test run")
        let button = pip.backButton
        XCTAssertTrue(pip.panel.titlebarAccessoryViewControllers.contains { $0 === button.accessory })
        XCTAssertEqual(button.accessory.layoutAttribute, .trailing)
        XCTAssertTrue(button.window === pip.panel)
        XCTAssertEqual(button.toolTip, "Back to tab")
        XCTAssertEqual(button.accessibilityLabel(), "Back to tab")
        XCTAssertNotNil(button.image)
        XCTAssertTrue(button.acceptsFirstMouse(for: nil), "one click, with another app in front")
        XCTAssertTrue(button.target === pip)
        XCTAssertEqual(pip.state["backShown"] as? Bool, true)

        // At the right of the title bar, above the page.
        let frame = try XCTUnwrap(pip.panel.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        let place = button.convert(button.bounds, to: nil)
        let page = pip.web.convert(pip.web.bounds, to: nil)
        XCTAssertGreaterThan(place.midX, frame.bounds.midX)
        XCTAssertGreaterThanOrEqual(place.minY, page.maxY - 0.5)
        XCTAssertLessThanOrEqual(place.maxX, frame.bounds.maxX)

        pip.close()
        XCTAssertNil(button.target, "a closed panel's button does nothing")
    }

    func testBackToTabBringsTheCallForwardAcrossSpacesAndClosesThePanel() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let prefs = browser.prefs
        let saved = (prefs.usesSpaces, prefs.floatsOnLeave)
        prefs.usesSpaces = true
        prefs.floatsOnLeave = false
        let first = browser.spaceID
        let second = Space(id: UUID(), name: "Second", colour: 1, sharesSignIns: true)
        Spaces.known[second.id] = second
        browser.spaces.append(second)
        defer {
            MeetPiPWindow.all.forEach { $0.close() }
            if browser.spaces.contains(where: { $0.id == first }) { browser.switchSpace(to: first) }
            browser.closeAll()
            Spaces.known[second.id] = nil
            (prefs.usesSpaces, prefs.floatsOnLeave) = saved
        }

        let call = Search.Tab(configuration: Web.configuration(space: first))
        let other = Search.Tab(configuration: Web.configuration(space: first))
        browser.showRow([call, other], active: other.id)
        browser.switchSpace(to: second.id)
        XCTAssertEqual(browser.spaceID, second.id)

        let pip = window(for: call, in: browser, auto: true)
        XCTAssertTrue(MeetPiPWindow.all.contains { $0 === pip })
        pip.backButton.performClick(nil)
        XCTAssertFalse(MeetPiPWindow.all.contains { $0 === pip }, "the panel closes, as Meet closes it on return")
        XCTAssertEqual(browser.spaceID, first, "the call's space")
        XCTAssertEqual(browser.activeID, call.id, "the call's tab in front")
    }
}
