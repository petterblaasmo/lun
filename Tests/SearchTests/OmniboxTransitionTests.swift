import AppKit
import SwiftUI
import XCTest
@testable import Search

@MainActor
final class OmniboxTransitionTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// In the page's pane, and over the whole window as people have it.
    func testFloatingFieldReopensAndDismissesInThePageAndOverTheWindow() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        let saved = (prefs.floatingNewTab, prefs.fieldOnWindow, prefs.defaultSidebar)
        defer {
            browser.closeAll()
            prefs.floatingNewTab = saved.0
            prefs.fieldOnWindow = saved.1
            prefs.defaultSidebar = saved.2
        }
        prefs.floatingNewTab = true
        prefs.defaultSidebar = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        tab.go(to: URL(string: "about:blank")!)
        // The empty fixture has no non-empty WebKit frame to reveal it.
        tab.web.showFirstFrame()

        for onWindow in [false, true] {
            prefs.fieldOnWindow = onWindow
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                                  styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ContentView(browser: browser))
            window.orderFrontRegardless()
            defer {
                ContentView.forget(browser)
                window.contentView = nil
                window.close()
            }
            try await Task.sleep(for: .milliseconds(400))
            let count = browser.tabs.count
            for _ in 0..<2 {
                browser.launch()
                try await Task.sleep(for: .milliseconds(600))
                XCTAssertTrue(browser.launching)
                XCTAssertEqual(browser.tabs.count, count)
                XCTAssertEqual(browser.activeID, tab.id)
                let content = try XCTUnwrap(window.contentView)
                let field = try XCTUnwrap(addressField(in: content))
                let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
                XCTAssertTrue(window.firstResponder === editor)

                browser.dismiss()
                try await Task.sleep(for: .milliseconds(400))
                XCTAssertFalse(browser.launching)
                XCTAssertNil(addressField(in: content))
                XCTAssertTrue(window.firstResponder === tab.web)
                let point = tab.web.convert(NSPoint(x: tab.web.bounds.midX, y: tab.web.bounds.midY), to: content.superview)
                let hit = content.hitTest(point)
                XCTAssertTrue(hit === tab.web || hit?.isDescendant(of: tab.web) == true,
                              "The mounted, empty omnibox must not intercept page clicks (over the window: \(onWindow))")
            }
        }
    }

    /// Settings › The field in the middle of the window: an empty tab's
    /// field, drawn by the window too, is in the middle of the page beside
    /// the column, where the page's own is, and the keys still its; an empty
    /// side of a pair keeps its own (#919). The window is never shown.
    func testBlankFieldDrawnByTheWindowIsInTheMiddleOfThePage() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        let saved = (prefs.fieldOnWindow, prefs.splitView, prefs.defaultSidebar, prefs.sidePosition, prefs.cards)
        defer {
            browser.closeAll()
            (prefs.fieldOnWindow, prefs.splitView, prefs.defaultSidebar, prefs.sidePosition, prefs.cards) = saved
        }
        prefs.fieldOnWindow = false
        prefs.splitView = true
        prefs.defaultSidebar = true
        prefs.cards = false
        browser.sidebar = true
        browser.folded = false
        browser.newTab()

        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1200, height: 800),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: ContentView(browser: browser))
        window.contentView = content
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
        }

        func fieldFrame() throws -> CGRect {
            let field = try XCTUnwrap(addressField(in: content))
            return field.convert(field.bounds, to: content)
        }

        // The text field sits a little right of its card's middle, after the
        // card's icon: the same inset wherever the card is, so it is measured
        // from the card centred on the page, the same with the column on
        // either side.
        var insets: [CGFloat] = []
        for side in [SidebarPosition.left, .right] {
            prefs.sidePosition = side
            prefs.fieldOnWindow = false
            try await Task.sleep(for: .milliseconds(450))
            let pageField = try fieldFrame()
            let column = browser.layout.columnWidth

            prefs.fieldOnWindow = true
            try await Task.sleep(for: .milliseconds(450))
            let windowField = try fieldFrame()
            insets.append(windowField.midX - content.bounds.midX - (side == .left ? column : -column) / 2)
            XCTAssertEqual(windowField.midX, pageField.midX, accuracy: 2)
            XCTAssertEqual(windowField.midY, pageField.midY, accuracy: 2)
        }
        XCTAssertEqual(insets[0], insets[1], accuracy: 2, "centred on the page, whichever side the column is on")

        browser.newTab()
        try await Task.sleep(for: .milliseconds(400))
        let field = try XCTUnwrap(addressField(in: content))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertTrue(window.firstResponder === editor)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
        editor.keyDown(with: key)
        XCTAssertEqual(browser.typed, "q")

        let page = try XCTUnwrap(browser.active)
        page.go(to: try XCTUnwrap(URL(string: "about:blank")))
        browser.startSplit()
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertTrue(browser.active?.isBlank == true && browser.activeSplit != nil)
        let left = page.web.convert(page.web.bounds, to: content)
        let right = try fieldFrame()
        XCTAssertGreaterThan(right.midX - insets[1], content.bounds.midX + 30)
        XCTAssertEqual(right.midX - insets[1], (left.maxX + content.bounds.maxX - browser.layout.columnWidth) / 2, accuracy: 8)
    }

    private func addressField(in view: NSView) -> AddressField.Field? {
        if let field = view as? AddressField.Field { return field }
        return view.subviews.compactMap { addressField(in: $0) }.first
    }
}
