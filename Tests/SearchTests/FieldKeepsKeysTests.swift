import AppKit
import SwiftUI
import XCTest
@testable import Search

/// ⌘T's field on a plain new tab (floating field off) keeps the keys from
/// what takes them without being asked (#356): a page view in the window
/// that WebKit makes first responder as its page arrives, or a view that
/// isn't typed into, as AppKit's key view loop or a SwiftUI focus update
/// hands them on. A click, or a field of ours, still takes them.
@MainActor
final class FieldKeepsKeysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// A view that takes the keys when asked: a switch or button with the
    /// Mac's keyboard navigation on, or the view a SwiftUI focus update
    /// hands them to.
    private final class Taker: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    /// A view that takes the keys again each time they're taken from it.
    private final class Insists: NSView {
        var armed = true
        var taken = 0
        override var acceptsFirstResponder: Bool { true }
        override func becomeFirstResponder() -> Bool {
            taken += 1
            return true
        }
        override func resignFirstResponder() -> Bool {
            if armed { DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } } }
            return true
        }
    }

    func testPlainNewTabFieldKeepsKeysFromUnaskedTakers() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let prefs = browser.prefs
        let saved = (prefs.floatingNewTab, prefs.defaultSidebar)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
            prefs.floatingNewTab = saved.0
            prefs.defaultSidebar = saved.1
        }
        prefs.floatingNewTab = false
        prefs.defaultSidebar = false
        browser.newTab()
        let pageTab = try XCTUnwrap(browser.active)
        pageTab.go(to: URL(string: "about:blank")!)
        pageTab.web.showFirstFrame()
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))

        // ⌘T from the page: a plain new tab, its field up and given the keys.
        browser.newTab()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNotEqual(browser.activeID, pageTab.id)
        XCTAssertFalse(browser.editing, "A plain new tab's field is up without editing set")
        let content = try XCTUnwrap(window.contentView)
        let field = try XCTUnwrap(addressField(in: content))
        XCTAssertTrue(hasKeys(field, in: window), "⌘T's field has the keys")

        // The page left behind, still in the window, unseen, as the stage
        // keeps one on a call or on its way out; WebKit asks for the keys
        // for it as its page arrives (WebPageProxy::makeFirstResponder).
        let page = pageTab.web
        page.alphaValue = 0
        content.addSubview(page)
        defer { page.removeFromSuperview() }
        window.makeFirstResponder(page)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(window.firstResponder === page, "A page that wasn't clicked doesn't take the keys from the field")
        XCTAssertTrue(hasKeys(field, in: window), "The field has the keys back after a page asked for them")

        // A view that isn't typed into, handed the keys unasked.
        let taker = Taker(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        content.addSubview(taker)
        defer { taker.removeFromSuperview() }
        window.makeFirstResponder(taker)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(hasKeys(field, in: window), "The field has the keys back from a view that took them unasked")

        // Let go of to nobody, as before (idea 1099).
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(hasKeys(field, in: window), "The field has the keys back from the window")

        // Something that takes them again at once keeps them, rather than
        // the two passing them back and forth.
        let insists = Insists(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        content.addSubview(insists)
        defer { insists.removeFromSuperview() }
        window.makeFirstResponder(insists)
        try await Task.sleep(for: .milliseconds(400))
        insists.armed = false
        XCTAssertTrue(window.firstResponder === insists, "What takes the keys again at once keeps them")
        XCTAssertLessThanOrEqual(insists.taken, 2, "The field took them back once, not over and over")

        // A text field of ours keeps what it took.
        let other = NSTextField(frame: NSRect(x: 0, y: 20, width: 100, height: 22))
        content.addSubview(other)
        defer { other.removeFromSuperview() }
        window.makeFirstResponder(other)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(other.currentEditor() != nil, "A text field that took the keys keeps them")

        // A click on the page takes them, and keeps them.
        window.makeFirstResponder(field)
        XCTAssertTrue(hasKeys(field, in: window))
        PageView.handedAsClick = true
        window.makeFirstResponder(page)
        PageView.handedAsClick = false
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(window.firstResponder === page, "A click on the page keeps the keys there")
    }

    private func hasKeys(_ field: AddressField.Field, in window: NSWindow) -> Bool {
        guard let editor = field.currentEditor() else { return false }
        return window.firstResponder === editor
    }

    private func addressField(in view: NSView) -> AddressField.Field? {
        if let field = view as? AddressField.Field { return field }
        return view.subviews.compactMap { addressField(in: $0) }.first
    }
}
