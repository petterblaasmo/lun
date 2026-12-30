import SwiftUI
import WebKit
import XCTest
@testable import Search

/// A key a page takes for itself, pressed again at once, is Lun's (#683,
/// #744): the first press stays the page's, a line says the second is
/// Lun's, and the second runs Lun's command without reaching the page.
@MainActor
final class PressAgainTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        ShortcutStore.shared.resetAll()
    }

    private func key(_ chars: String, code: UInt16, at time: TimeInterval, flags: NSEvent.ModifierFlags = .command,
                     held: Bool = false, window: Int = 0) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: time,
                                       windowNumber: window, context: nil, characters: chars,
                                       charactersIgnoringModifiers: chars, isARepeat: held, keyCode: code))
    }

    // MARK: - who a press is for

    func testAPressHandedBackUnusedIsLunsAsBefore() throws {
        let presses = PressAgain()
        let first = try key("s", code: 1, at: 100)
        XCTAssertEqual(presses.turn(first, counts: true), .page)
        XCTAssertTrue(presses.holds(first))
        XCTAssertEqual(presses.turn(first, counts: true), .search, "WebKit handed it back: the page left it unused")
        XCTAssertFalse(presses.holds(first))
    }

    func testASecondPressOfAKeyThePageUsedIsLuns() throws {
        let presses = PressAgain()
        let first = try key("s", code: 1, at: 100)
        XCTAssertEqual(presses.turn(first, counts: true), .page)
        let second = try key("s", code: 1, at: 100.6)
        XCTAssertEqual(presses.turn(second, counts: true), .search)
        XCTAssertFalse(presses.holds(first))
        // The first, handed back only now, goes nowhere: Lun has acted once.
        XCTAssertEqual(presses.turn(first, counts: true), .spent)
        // A third press is a first again.
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 101), counts: true), .page)
    }

    func testASecondPressTooLateIsThePagesAgain() throws {
        let presses = PressAgain()
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100), counts: true), .page)
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100 + PressAgain.within + 0.1), counts: true), .page)
    }

    func testAKeyHeldDownIsOnePress() throws {
        let presses = PressAgain()
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100), counts: true), .page)
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100.5, held: true), counts: true), .page)
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100.6, held: true), counts: true), .page)
    }

    func testAnotherKeyOrAnotherModifierIsNotASecondPress() throws {
        let presses = PressAgain()
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100), counts: true), .page)
        XCTAssertEqual(presses.turn(try key("f", code: 3, at: 100.3), counts: true), .page)
        XCTAssertEqual(presses.turn(try key("s", code: 1, at: 100.6, flags: [.command, .shift]), counts: true), .page)
    }

    func testAKeyThatDoesntCountIsAlwaysThePages() throws {
        let presses = PressAgain()
        XCTAssertEqual(presses.turn(try key("z", code: 6, at: 100), counts: false), .page)
        XCTAssertEqual(presses.turn(try key("z", code: 6, at: 100.3), counts: false), .page)
    }

    // MARK: - which keys

    func testTheKeysPressedAgainOnPurposeStayThePages() {
        for kept in ["z", "g", "+", "-", "0", "[", "]", "v"] {
            XCTAssertNil(PressAgain.command(for: KeyCombo(kept)), "⌘\(kept)")
        }
        XCTAssertNil(PressAgain.command(for: KeyCombo("g", shift: true)), "⇧⌘G, Find Previous")
        XCTAssertNil(PressAgain.command(for: KeyCombo("left")), "⌘←, which moves the caret")
        XCTAssertNil(PressAgain.command(for: KeyCombo("tab", command: false, control: true)), "⌃Tab, never the page's first")
        XCTAssertNil(PressAgain.command(for: KeyCombo("e")), "a key Lun has no command on")
    }

    func testLunsOtherKeysCountWhereverTheyAre() {
        XCTAssertEqual(PressAgain.command(for: KeyCombo("s"))?.id, "view.fold")
        XCTAssertEqual(PressAgain.command(for: KeyCombo("s", shift: true))?.id, "view.sidebar")
        XCTAssertEqual(PressAgain.command(for: KeyCombo("f"))?.id, "edit.find")
        XCTAssertEqual(PressAgain.command(for: KeyCombo("k"))?.id, "tabs.search")
        XCTAssertEqual(PressAgain.command(for: KeyCombo("r", option: true))?.id, "view.reader")
        ShortcutStore.shared.assign(KeyCombo("s", option: true), to: "view.fold")
        defer { ShortcutStore.shared.resetAll() }
        XCTAssertNil(PressAgain.command(for: KeyCombo("s")), "moved off ⌘S, the fold no longer counts there")
        XCTAssertEqual(PressAgain.command(for: KeyCombo("s", option: true))?.id, "view.fold")
    }

    func testTheLineNamesTheSiteTheKeyAndTheCommand() throws {
        let fold = try XCTUnwrap(Command.named("view.fold"))
        let find = try XCTUnwrap(Command.named("edit.find"))
        XCTAssertEqual(PressAgain.words(host: "docs.google.com", combo: KeyCombo("s"), command: fold),
                       "Google uses ⌘S. Press again for Hide Sidebar or Tab Bar")
        XCTAssertEqual(PressAgain.words(host: nil, combo: KeyCombo("f"), command: find),
                       "This page uses ⌘F. Press again for Find on Page")
    }

    // MARK: - in a window, with a page that takes the key

    /// A page whose keydown listener calls preventDefault on ⌘S, as Google
    /// Docs does: the first ⌘S is the page's and the line comes up; the
    /// second folds the column and never reaches the page.
    func testAPageThatTakesTheKeyGivesItUpOnTheSecondPress() async throws {
        try await pressedTwice("s", code: 1, line: "uses ⌘S. Press again for Hide Sidebar or Tab Bar") { $0.folded }
    }

    /// The same for ⌘K, which Slack and GitHub open a menu of their own
    /// with: the second press raises Search Tabs over it.
    func testAPageWithItsOwnCommandKGetsItFirst() async throws {
        try await pressedTwice("k", code: 40, line: "uses ⌘K. Press again for Search Tabs") { $0.summoning }
    }

    /// ⌘D where it is Duplicate Tab's still (ShortcutStore.settle), kept
    /// among the keys you changed: an editor's own ⌘D comes first there all
    /// the same, as it always did.
    func testAPageWithItsOwnCommandDGetsItFirstOnALunFromBefore() async throws {
        ShortcutStore.shared.assign(KeyCombo("d"), to: "tabs.duplicate")
        defer { ShortcutStore.shared.resetAll() }
        try await pressedTwice("d", code: 2, line: "uses ⌘D. Press again for Duplicate Tab") { $0.tabs.count > 1 }
    }

    /// Presses ⌘ and `chars` twice on a page that takes it. `state` is what
    /// Lun's command changes: not by the first press, by the second.
    private func pressedTwice(_ chars: String, code: UInt16, line: String,
                              state: (Browser) -> Bool) async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = try XCTUnwrap(window.contentView)
        let hosting = NSHostingView(rootView: ContentView(browser: browser))
        hosting.frame = root.bounds
        root.addSubview(hosting)
        window.orderBack(nil)
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
        }
        let id = ObjectIdentifier(browser)
        for _ in 0..<50 where ContentView.keyHooks[id] == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let take = try XCTUnwrap(ContentView.keyHooks[id])

        let tab = try XCTUnwrap(browser.active)
        let web = tab.web
        web.loadHTMLString("""
            <!doctype html><title>doc</title><p>a document
            <script>
            window.saw = [];
            addEventListener('keydown', e => {
              if (e.metaKey && e.key === '\(chars)') { saw.push(e.key); e.preventDefault(); }
            }, true);
            </script>
            """, baseURL: URL(string: "https://docs.example.com/d/1"))
        for _ in 0..<250 where web.isLoading || web.url == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        for _ in 0..<50 where web.window == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(window.makeFirstResponder(web), "the page has the keys")

        func saw() async throws -> [String] {
            try await web.evaluateJavaScript("saw") as? [String] ?? []
        }
        let before = state(browser)
        let start = ProcessInfo.processInfo.systemUptime

        let first = try key(chars, code: code, at: start, window: window.windowNumber)
        XCTAssertTrue(take(first) === first, "the first press goes on to the page")
        _ = web.performKeyEquivalent(with: first)
        for _ in 0..<50 where browser.announcement == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let page = try await saw()
        XCTAssertEqual(page, [chars])
        XCTAssertEqual(state(browser), before, "the page had it, not Lun")
        XCTAssertTrue(browser.announcement?.hasSuffix(line) == true,
                      browser.announcement ?? "no line")

        let second = try key(chars, code: code, at: start + 0.7, window: window.windowNumber)
        XCTAssertNil(take(second), "the second press is Lun's")
        XCTAssertNotEqual(state(browser), before, "Lun's command ran")
        XCTAssertNil(browser.announcement, "the line is taken down once it has done what it said")
        try await Task.sleep(for: .milliseconds(300))
        let after = try await saw()
        XCTAssertEqual(after, [chars], "the page never had the second")
    }
}
