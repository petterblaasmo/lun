import AppKit
import XCTest
@testable import Search

/// A domain in its own letters in the address field (#1567), by the check
/// the tab and the address line already use (Hosts.display): blåbær.no as
/// it is written, xn--… kept for a name that could pass for another, and
/// the real address for whatever leaves the field.
@MainActor
final class InternationalAddressTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let berries = URL(string: "https://www.xn--blbr-roah.no/b%C3%A6r?side=2#kart")!
    private let front = URL(string: "https://front.example/")!

    func testOnlyTheHostIsSpelledOutAndItGoesBackToTheSamePage() throws {
        XCTAssertEqual(Address.displayed(berries), "https://www.blåbær.no/b%C3%A6r?side=2#kart")
        XCTAssertEqual(Address.editable(berries), "www.blåbær.no/b%C3%A6r?side=2#kart")
        XCTAssertEqual(Address.pretty(berries), "blåbær.no/b%C3%A6r")
        for page in ["https://xn--blbr-roah.no/", "http://xn--blbr-roah.no:8080/a", "https://kart.xn--blbr-roah.no/?fra=xn--blbr-roah.no",
                     "https://xn--fiqs8s.xn--fiqs8s/", "https://xn--mgbh0fb.com/x"] {
            let url = try XCTUnwrap(URL(string: page))
            let shown = Address.editable(url)
            XCTAssertFalse(try XCTUnwrap(shown.split(separator: "?").first).contains("xn--"), shown)
            let back = try XCTUnwrap(Address.url(from: shown), shown).absoluteString
            XCTAssertTrue(back == page || back + "/" == page, "\(page) shown as \(shown) went to \(back)")
        }
        // Elsewhere in the address it is only text.
        let path = URL(string: "https://front.example/xn--blbr-roah.no")!
        XCTAssertEqual(Address.displayed(path), path.absoluteString)
    }

    func testANameThatCouldFoolSomeoneStaysPunycode() throws {
        for name in ["аррӏе.com", "аpple.com", "gοοgle.com", "ạpple.com", "gıthub.com", "аррӏе.github.io"] {
            let page = "https://" + Hosts.ascii(name) + "/"
            let url = try XCTUnwrap(URL(string: page))
            XCTAssertEqual(Address.displayed(url), page, name)
            XCTAssertEqual(Address.editable(url), Hosts.ascii(name), name)
            XCTAssertEqual(Address.pretty(url), Hosts.ascii(name), name)
        }
    }

    func testATypedNameReadsTheSameBeforeItsPageIsThere() throws {
        XCTAssertEqual(Address.pretty(try XCTUnwrap(Address.url(from: "blåbær.no/kart"))), "blåbær.no/kart")
        XCTAssertEqual(Address.pretty(try XCTUnwrap(Address.url(from: "gıthub.com"))), Hosts.ascii("gıthub.com"))
    }

    // MARK: - ⌘L's field

    func testTheFieldShowsTheNameAndCopiesTheAddress() throws {
        try withBrowser { browser in
            try XCTUnwrap(browser.active).go(to: berries)
            browser.edit()
            let shown = "https://www.blåbær.no/b%C3%A6r?side=2#kart"
            XCTAssertEqual(browser.typed, shown)
            let whole = NSRange(location: 0, length: (shown as NSString).length)
            XCTAssertEqual(browser.copiedFieldAddress(shown, selection: whole), berries.absoluteString)
            XCTAssertNil(browser.copiedFieldAddress(shown, selection: NSRange(location: 0, length: 8)), "a part goes as it is")
            XCTAssertNil(browser.copiedFieldAddress("blåbær", selection: NSRange(location: 0, length: 6)), "so do words typed")
            browser.submit()
            XCTAssertEqual(browser.active?.address, berries, "Return on it as it stands is the same page")

            // Never carried into a new tab's field as if it had been typed.
            browser.edit()
            browser.launch()
            XCTAssertEqual(browser.typed, "")
        }
    }

    func testDraggingTheWholeAddressOutGivesTheRealOne() throws {
        let field = AddressField.Field(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.addSubview(field)
        // As AddressField makes it: the cell hands its direction to the editor.
        field.cell?.baseWritingDirection = .leftToRight
        field.stringValue = "blåbær.no"
        let page = try XCTUnwrap(URL(string: "https://xn--blbr-roah.no/"))
        field.copyExpandedAddress = { Address.copied($0, selection: $1, from: page) }
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertEqual(editor.baseWritingDirection, .leftToRight)
        let board = NSPasteboard(name: NSPasteboard.Name("InternationalAddressTests-\(getpid())"))
        defer { board.releaseGlobally() }

        // As AppKit asks for a drag: every type the editor says it writes.
        editor.selectAll(nil)
        XCTAssertTrue(editor.writeSelection(to: board, types: editor.writablePasteboardTypes))
        XCTAssertEqual(board.string(forType: .string), page.absoluteString)
        XCTAssertNil(board.data(forType: .rtf), "the rich text would have the spelling shown")

        editor.setSelectedRange(NSRange(location: 0, length: 6))
        XCTAssertTrue(editor.writeSelection(to: board, types: editor.writablePasteboardTypes))
        XCTAssertEqual(board.string(forType: .string), "blåbær")
    }

    // MARK: - suggestions

    func testAVisitedSiteIsFoundAndFinishedByEitherSpelling() throws {
        try withBrowser { browser in
            browser.launch()
            browser.typed = "blåb"
            XCTAssertEqual(browser.completed, "blåbær.no")
            browser.submit()
            XCTAssertEqual(browser.active?.address?.host(), "www.xn--blbr-roah.no")

            let found = browser.history.suggestions(for: "xn--blbr")
            XCTAssertTrue(found.contains { $0.key.hasPrefix("www.blåbær.no") }, "\(found.map(\.key))")
            XCTAssertFalse(browser.history.everything(matching: "xn--blbr").isEmpty)
        }
    }

    func testABookmarkIsFoundByTheNameAsItIsRead() throws {
        try withBrowser { browser in
            let page = try XCTUnwrap(URL(string: "https://xn--blbr-roah.no/turer"))
            let kept = try XCTUnwrap(browser.bookmarks.add(page, title: "Turer"))
            defer { browser.bookmarks.remove(kept.id) }
            for typed in ["blåbær", "xn--blbr"] {
                XCTAssertEqual(browser.bookmarks.places(for: typed, limit: 3).found.map(\.key), ["blåbær.no/turer"], typed)
            }
        }
    }

    func testARightToLeftNameKeepsItsEndingLast() {
        XCTAssertEqual(AtRestLine.leftToRight("مثال.com"), "\u{200E}مثال.com")
        XCTAssertEqual(AtRestLine.leftToRight("example.com"), "example.com")
    }

    // MARK: - the world

    private func withBrowser(_ body: (Browser) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let prefs = browser.prefs
        let saved = (prefs.returnTakesTop, prefs.arcTabPopup, prefs.engineSuggests, prefs.commandBar, prefs.floatingNewTab)
        browser.history.record(berries, title: "Kart")
        defer {
            browser.history.forget(History.identity(for: berries))
            if let site = URL(string: "/", relativeTo: berries) { browser.history.forget(History.identity(for: site.absoluteURL)) }
            browser.closeAll()
            (prefs.returnTakesTop, prefs.arcTabPopup, prefs.engineSuggests, prefs.commandBar, prefs.floatingNewTab) = saved
        }
        prefs.returnTakesTop = true
        prefs.arcTabPopup = true
        prefs.engineSuggests = false
        prefs.commandBar = false
        prefs.floatingNewTab = true
        browser.newTab()
        try XCTUnwrap(browser.active).go(to: front)
        try body(browser)
    }
}
