import AppKit
import SwiftUI
import XCTest
@testable import Search

/// One overlay holds the keyboard at a time: Welcome, the list of what is
/// hidden on a site, the bookmarks' list, ⌘K's field, the picker, the card
/// for a new space and a tab's own field. And ⌘K ends when its field is put
/// away, by whatever puts it away.
@MainActor
final class OverlayOwnerTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testPuttingTheFieldAwayEndsTheSwitcher() throws {
        let browser = try makeBrowser()
        defer { browser.closeAll() }
        browser.summon()
        XCTAssertTrue(browser.summoning)
        XCTAssertEqual(browser.fieldMode, .switcher)

        // What a link from another app, Paste and Go and a page opening a
        // tab each do to the field.
        browser.editing = false
        XCTAssertFalse(browser.summoning, "⌃Tab's switcher is no longer refused")
        XCTAssertEqual(browser.fieldMode, .blank)
    }

    func testRaisingOnePutsAwayTheOneUp() throws {
        let browser = try makeBrowser()
        defer { browser.closeAll() }
        browser.bookmarksOpen = true
        browser.reviewing = true
        XCTAssertTrue(browser.reviewing)
        XCTAssertFalse(browser.bookmarksOpen, "the hidden list replaces the bookmarks' list")

        browser.summon()
        XCTAssertTrue(browser.summoning)
        XCTAssertFalse(browser.reviewing)

        // The switcher's field goes with the switcher.
        browser.bookmarksOpen = true
        XCTAssertTrue(browser.bookmarksOpen)
        XCTAssertFalse(browser.summoning)
        XCTAssertFalse(browser.editing, "⌘K's field is not left under the list")

        // Putting away one that isn't up leaves the one that is.
        browser.reviewing = false
        XCTAssertTrue(browser.bookmarksOpen)
    }

    func testWelcomeHasTheKeyboardToItself() throws {
        let browser = try makeBrowser()
        defer { browser.closeAll() }
        browser.reviewing = true
        browser.welcoming = true
        XCTAssertFalse(browser.reviewing, "Welcome puts away what was up")

        browser.reviewing = true
        browser.bookmarksOpen = true
        browser.summon()
        XCTAssertFalse(browser.reviewing, "nothing comes up over Welcome")
        XCTAssertFalse(browser.bookmarksOpen)
        XCTAssertFalse(browser.summoning)
        XCTAssertFalse(browser.editing)
        XCTAssertTrue(browser.welcoming, "Welcome is left by its own button")

        browser.welcoming = false
        browser.reviewing = true
        XCTAssertTrue(browser.reviewing)
    }

    /// The pointer picking things to hide, the card for a new space and a
    /// tab's own field each stayed up under ⌘K's field and under each other.
    func testThePickerTheCardAndATabsFieldGoAsAnotherComes() throws {
        let browser = try makeBrowser()
        defer { browser.closeAll() }
        let tab = try XCTUnwrap(browser.active)

        browser.toggleHiding()
        XCTAssertTrue(browser.veiling)
        browser.summon()
        XCTAssertTrue(browser.summoning)
        XCTAssertFalse(browser.veiling, "⌘K puts the picker away")

        browser.toggleHiding()
        XCTAssertTrue(browser.veiling)
        XCTAssertFalse(browser.summoning, "and the picker ⌘K")
        XCTAssertFalse(browser.editing, "its field with it")

        browser.makingSpace = true
        XCTAssertTrue(browser.makingSpace)
        XCTAssertFalse(browser.veiling, "the card for a new space puts the picker away")

        browser.summon()
        XCTAssertFalse(browser.makingSpace, "⌘K the card")
        browser.makingSpace = true
        XCTAssertFalse(browser.summoning, "and the card ⌘K")

        browser.beginTabRename(tab)
        XCTAssertEqual(browser.editingTab, tab.id)
        XCTAssertFalse(browser.makingSpace, "a tab's field the card")

        browser.toggleHiding()
        XCTAssertTrue(browser.veiling)
        XCTAssertNil(browser.editingTab, "the picker a tab's field")

        browser.beginTabEdit(tab, card: false)
        XCTAssertEqual(browser.editingTab, tab.id)
        XCTAssertFalse(browser.veiling, "and a tab's field the picker")

        browser.summon()
        browser.beginTabRename(tab)
        XCTAssertEqual(browser.editingTab, tab.id)
        XCTAssertFalse(browser.summoning, "a tab's field ⌘K")
        XCTAssertFalse(browser.editing)
    }

    func testTheyGoForTheOtherFourAsWell() throws {
        let browser = try makeBrowser()
        defer { browser.closeAll() }
        let tab = try XCTUnwrap(browser.active)

        browser.toggleHiding()
        browser.reviewing = true
        XCTAssertFalse(browser.veiling, "the hidden list ends the picking under it")

        browser.bookmarksOpen = true
        browser.beginTabRename(tab)
        XCTAssertFalse(browser.bookmarksOpen)
        browser.bookmarksOpen = true
        XCTAssertNil(browser.editingTab)

        browser.welcoming = true
        browser.toggleHiding()
        browser.beginTabRename(tab)
        XCTAssertFalse(browser.veiling, "nothing comes up over Welcome")
        XCTAssertNil(browser.editingTab)
    }

    /// A peek is a page, not one of them: ⌘K over it is a way to another
    /// tab, and the peek is still there for the tab it belongs to.
    func testAPeekStaysUnderTheSwitcher() throws {
        let browser = try makeBrowser()
        defer { browser.closeAll() }
        browser.peek(try XCTUnwrap(URL(string: "https://two.example/")), from: try XCTUnwrap(browser.active))
        XCTAssertNotNil(browser.peekTab)
        browser.summon()
        XCTAssertTrue(browser.summoning)
        XCTAssertNotNil(browser.peekTab)
        browser.closePeek()
    }

    /// Through the window's own keys: ⌘K's field over the picker has the
    /// keyboard, and Escape put away the picker under it and left the field;
    /// ⌘Z in the field brought back what was hidden.
    func testEscapeAndUndoAreTheFieldsOverThePicker() async throws {
        let browser = try makeBrowser()
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        window.orderBack(nil)
        browser.window = window
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
        }
        var hook: ((NSEvent) -> NSEvent?)?
        for _ in 0..<50 {
            hook = ContentView.keyHooks[ObjectIdentifier(browser)]
            if hook != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let take = try XCTUnwrap(hook)
        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: code))
        }
        try await Task.sleep(for: .milliseconds(300))
        browser.toggleHiding()
        browser.summon()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(browser.summoning)
        XCTAssertFalse(browser.veiling)
        let undo = try key(6, "z", .command)
        XCTAssertTrue(take(undo) === undo, "⌘Z is the field's")
        XCTAssertNil(take(try key(53, "\u{1b}")))
        XCTAssertFalse(browser.summoning, "one Escape, and the field is away")
        XCTAssertFalse(browser.editing)
    }

    /// A browser on a page: the field raised over a page is put away whole,
    /// where a blank tab's own field stays.
    private func makeBrowser() throws -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let tab = try XCTUnwrap(browser.active ?? browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://one.example/")), title: "one")
        XCTAssertEqual(browser.active?.isBlank, false)
        return browser
    }
}
