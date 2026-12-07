import AppKit
import SwiftUI
import XCTest
@testable import Search

/// ⌘T from a page with The field in the middle of the window and Split View
/// on: the window's field for the new tab is made, then the field of the
/// pane just left, which never reaches a window. The window's field stays
/// the one on show and takes the keys (#1125).
@MainActor
final class NewTabFieldFocusTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testFieldOfPageJustLeftDoesNotTakeOverFromNewTabsField() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let prefs = browser.prefs
        let saved = prefs.floatingNewTab
        prefs.floatingNewTab = false
        defer {
            prefs.floatingNewTab = saved
            browser.closeAll()
        }
        if browser.tabs.isEmpty { browser.newTab() }
        let left = browser.tabs[0].id
        browser.tabs[0].restore(url: URL(string: "https://example.com/")!, title: "Example")
        browser.activeID = left
        browser.newTab()
        XCTAssertNotEqual(left, browser.activeID, "the page left is not the tab in front")
        XCTAssertTrue(browser.fieldShowing, "⌘T's field is up")

        // The window's field for the new tab, in a window.
        let host = NSHostingView(rootView: AddressField(browser: browser, tab: browser.activeID, size: 14)
            .frame(width: 300, height: 32))
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 80)
        let other = Focusable(frame: NSRect(x: 0, y: 40, width: 100, height: 30))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 80))
        container.addSubview(host)
        container.addSubview(other)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 320, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        let field = try XCTUnwrap(addressField(in: host), "expected the new tab's AddressField.Field")
        XCTAssertTrue(field.wanted?() == true)

        // The pane of the page just left, made after the window's field and
        // gone before it has a window.
        let pane = NSHostingView(rootView: AddressField(browser: browser, tab: left, size: 14)
            .frame(width: 300, height: 32))
        pane.frame = NSRect(x: 0, y: 0, width: 320, height: 80)
        pane.layoutSubtreeIfNeeded()
        let stale = try XCTUnwrap(addressField(in: pane), "expected the left page's AddressField.Field")
        XCTAssertFalse(stale.wanted?() == true, "a field over a page no longer in front never wants the keys")
        XCTAssertTrue(field.wanted?() == true, "the new tab's field stays the one on show")

        // Away and asked for again, as ⌘T's request reaches it.
        XCTAssertTrue(window.makeFirstResponder(other))
        browser.giveFieldTheKeys()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertNotNil(field.currentEditor(), "the new tab's field takes the keys")
        withExtendedLifetime(pane) {}
    }

    private func addressField(in view: NSView) -> AddressField.Field? {
        if let field = view as? AddressField.Field { return field }
        return view.subviews.compactMap { addressField(in: $0) }.first
    }
}

private final class Focusable: NSView {
    override var acceptsFirstResponder: Bool { true }
}
