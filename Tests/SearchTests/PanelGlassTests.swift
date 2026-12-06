import AppKit
import SwiftUI
import XCTest
@testable import Search

/// #1001 (upstream #2092): with Glass on, ⌘L's and ⌘K's field, the list
/// under it and the ⌃Tab switcher wear the window's glass, Liquid or
/// frosted as Glass › Style has it, rather than a solid panel. With Glass
/// off and in full screen they keep the solid one.
@MainActor
final class PanelGlassTests: XCTestCase {
    private var browser: Browser?
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        browser?.closeAll()
        restore?()
        try await super.tearDown()
    }

    func testThePanelsWearTheWindowsGlass() {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let previous = (prefs.glass, prefs.glassStyle)
        restore = { (prefs.glass, prefs.glassStyle) = previous }
        prefs.glass = false
        prefs.glassStyle = .frosted
        let browser = Browser(record: WindowRecord())
        self.browser = browser

        XCTAssertNil(browser.panelGlass, "Glass off: the solid panel")

        prefs.glass = true
        XCTAssertEqual(browser.panelGlass, .frosted)
        prefs.glassStyle = .liquid
        XCTAssertEqual(browser.panelGlass, .liquid, "as Glass › Style has it")

        browser.fullScreen = true
        XCTAssertNil(browser.panelGlass, "full screen: nothing behind the window, the solid panel")
        browser.fullScreen = false
    }

    /// The ink on a pane keeps a veil of the panel's own colour under it:
    /// more on Liquid Glass, which is clear, than on the milky frosted blur.
    func testTheInkHasAVeilUnderIt() {
        let liquid = PanelGlass<RoundedRectangle>.veil(.liquid)
        let frosted = PanelGlass<RoundedRectangle>.veil(.frosted)
        XCTAssertGreaterThan(liquid, frosted)
        XCTAssertGreaterThan(frosted, 0)
        XCTAssertLessThan(liquid, 1)
    }
}
