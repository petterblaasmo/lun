import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The downloads card stands by the button that can be seen. With Settings ›
/// Buttons at the top on, the column draws the doors at its foot as well as
/// up in the lights' row and hides whichever it isn't using; both buttons
/// heard the list being asked for, and the hidden one at the top won, so the
/// card hung from the column's top instead of its foot (#1350).
@MainActor
final class DownloadsAnchorTests: XCTestCase {
    private var window: NSWindow?
    private var browser: Browser?
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        browser?.downloadsHanging = false
        window?.contentView = nil
        window?.close()
        browser?.closeAll()
        restore?()
        window = nil
        browser = nil
        try await settle()
        try await super.tearDown()
    }

    func testCardStandsByTheFootWhenTheDoorsHaveNoRoomUp() async throws {
        let panel = try await hang(columnWidth: 250)
        let column = try XCTUnwrap(window)
        XCTAssertLessThan(panel.frame.midY, column.frame.midY,
                          "the doors are at the foot: the card hangs beside them, not from the top")
    }

    /// Downloads are on the Library's door, the foot's first (SideFoot): the
    /// card stands over it, clear of the spaces in the same row.
    func testCardStandsOverTheLibrarysDoor() async throws {
        let panel = try await hang(columnWidth: 250, doorsUp: false)
        let column = try XCTUnwrap(window)
        XCTAssertLessThan(panel.frame.midY, column.frame.midY, "at the foot")
        let card = panel.frame.insetBy(dx: DownloadsFloat.margin, dy: 0)
        XCTAssertEqual(card.minX, column.frame.minX + Metrics.sideInset, accuracy: 1, "its left edge with the button's")
        XCTAssertGreaterThanOrEqual(panel.frame.minY, column.frame.minY + 10 + 26 - 0.5, "over the row, not across it")
    }

    func testCardHangsFromTheDoorsUpWhenTheyFit() async throws {
        let panel = try await hang(columnWidth: 420)
        let column = try XCTUnwrap(window)
        XCTAssertGreaterThan(panel.frame.midY, column.frame.midY,
                             "the doors are up in the lights' row: the card hangs from them")
    }

    /// With the address above the page the button is in that row, not at the
    /// column's foot: the row stays when the column is folded away, and the
    /// card hangs under it, nothing downloaded yet or not.
    func testCardHangsFromTheRowAboveThePageWithTheColumnFoldedAway() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.alwaysShowsDownloads, prefs.downloadsOpening)
        restore = {
            (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.alwaysShowsDownloads, prefs.downloadsOpening) = before
        }
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = true
        browser.prefs.addressPlace = .page
        browser.prefs.alwaysShowsDownloads = true
        browser.prefs.downloadsOpening = .popover
        browser.folded = true
        XCTAssertTrue(browser.fetches.entries.isEmpty)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Toolbar(browser: browser, prefs: browser.prefs)
            .frame(maxHeight: .infinity, alignment: .top))
        window.orderFrontRegardless()
        self.window = window
        try await settle()
        browser.showDownloads()
        try await settle()
        let panel = try XCTUnwrap(window.childWindows?.first, "the card must be showing")
        XCTAssertLessThan(panel.frame.maxY, window.frame.maxY, "under the row")
        XCTAssertGreaterThan(panel.frame.midX, window.frame.midX, "at the row's far end, where its button is")
    }

    private func hang(columnWidth: CGFloat, doorsUp: Bool = true) async throws -> NSWindow {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.doorsUp, prefs.alwaysShowsDownloads, prefs.downloadsOpening, prefs.sideWidth)
        restore = {
            (prefs.defaultSidebar, prefs.doorsUp, prefs.alwaysShowsDownloads, prefs.downloadsOpening, prefs.sideWidth) = before
        }
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.prefs.defaultSidebar = true
        browser.prefs.doorsUp = doorsUp
        browser.prefs.alwaysShowsDownloads = true
        browser.prefs.downloadsOpening = .popover
        browser.prefs.sideWidth = columnWidth
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: columnWidth, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        self.window = window
        try await settle()
        browser.showDownloads()
        try await settle()
        return try XCTUnwrap(window.childWindows?.first, "the card must be showing")
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }
}
