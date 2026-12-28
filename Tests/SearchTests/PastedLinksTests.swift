import AppKit
import XCTest
@testable import Search

/// Several links pasted in the address field (PastedLinks.swift).
@MainActor
final class PastedLinksTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - what is a list

    func testOnlyAddressesAndTwoOrMore() {
        XCTAssertNil(PastedLinks("https://a.example/1"))
        XCTAssertNil(PastedLinks("https://a.example/1\n"))
        XCTAssertNil(PastedLinks("see https://a.example/1 https://b.example/2"), "a sentence is a search")
        XCTAssertNil(PastedLinks("https://a.example/1 mailto:ann@a.example"))
        XCTAssertNil(PastedLinks("https://a.example/1 ann@a.example"))
        XCTAssertNil(PastedLinks("https://a.example/1 file:///Users/me/a.html"))
        XCTAssertNil(PastedLinks("https://a.example/1 lun://settings"))
        let list = PastedLinks("https://a.example/1\r\n\r\n  b.example/2,\nlocalhost:3000;\n")
        XCTAssertEqual(list?.urls.map(\.absoluteString), ["https://a.example/1", "https://b.example/2", "http://localhost:3000"])
        XCTAssertEqual(list?.title, "Open 3 Links")
        XCTAssertEqual(list?.bare, false)
        XCTAssertEqual(PastedLinks("a.example b.example")?.bare, true)
    }

    func testDoublesOnceAndPartsOfAPageApart() {
        let list = PastedLinks("https://a.example/1 https://A.example/1 https://a.example/1#two https://b.example")
        XCTAssertEqual(list?.urls.map(\.absoluteString), ["https://a.example/1", "https://a.example/1#two", "https://b.example"])
        let one = PastedLinks("https://a.example/1 https://a.example/1")
        XCTAssertEqual(one?.urls.count, 1)
        XCTAssertEqual(one?.title, "Open Link")
    }

    func testFiftyAtMostAndSaysSo() {
        let list = PastedLinks((1...73).map { "https://a.example/\($0)" }.joined(separator: "\n"))
        XCTAssertEqual(list?.urls.count, 50)
        XCTAssertEqual(list?.urls.last?.absoluteString, "https://a.example/50")
        XCTAssertEqual(list?.title, "Open the First 50 of 73 Links")
        XCTAssertEqual(PastedLinks((1...50).map { "https://a.example/\($0)" }.joined(separator: " "))?.title, "Open 50 Links")
    }

    // MARK: - in the field

    func testAPasteOfLinesReachesTheFieldAsAList() throws {
        let field = AddressField.Field(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let board = NSPasteboard(name: NSPasteboard.Name("PastedLinksTests.\(UUID().uuidString)"))
        defer {
            window.close()
            board.releaseGlobally()
        }
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)

        for bare in [false, true] {
            let lines = ["a.example/1", "b.example/2", "c.example/3"].map { bare ? $0 : "https://" + $0 }
            board.clearContents()
            board.setString(lines.joined(separator: "\n") + "\n", forType: .string)
            editor.selectAll(nil)
            XCTAssertTrue(editor.readSelection(from: board))
            XCTAssertEqual(field.stringValue, lines.joined(separator: " "))
            XCTAssertEqual(PastedLinks.offered(for: field.stringValue)?.urls.count, 3, field.stringValue)
        }
        // Lines of words too, into the middle of what is there.
        editor.selectAll(nil)
        editor.insertText("ab", replacementRange: editor.selectedRange())
        board.clearContents()
        board.setString("one\r\n\r\ntwo\n", forType: .string)
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        XCTAssertTrue(editor.readSelection(from: board))
        XCTAssertEqual(field.stringValue, "aone twob")
        XCTAssertNil(PastedLinks.offered(for: "a.example/1 b.example/9"), "bare names typed by hand stay a search")
        XCTAssertNotNil(PastedLinks.offered(for: "https://a.example/1 b.example/9"))
    }

    func testReturnGoesToTheRowAndThenOpensThem() throws {
        try withPage { browser, page in
            let text = "https://127.0.0.1:9/a https://127.0.0.1:9/b https://127.0.0.1:9/c"
            browser.typed = text
            XCTAssertEqual(browser.offers.map(\.key), ["Open 3 Links"])
            XCTAssertNil(browser.picked)
            browser.submit()
            XCTAssertEqual(browser.tabs.count, 1, "one press opens nothing")
            XCTAssertEqual(browser.picked, 0)
            XCTAssertEqual(browser.completed, text, "the field keeps what was pasted")
            browser.submit()

            XCTAssertEqual(browser.tabs.dropFirst().compactMap { $0.address?.path }, ["/a", "/b", "/c"])
            XCTAssertEqual(browser.active?.address?.path, "/a")
            XCTAssertEqual(browser.tabs.dropFirst().map(\.asleep), [false, true, true])
            XCTAssertEqual(browser.tabs.first?.id, page.id)
            XCTAssertEqual(browser.typed, "")
        }
    }

    func testAnEmptyTabBecomesTheFirst() throws {
        try withPage { browser, _ in
            browser.newTab()
            let blank = try XCTUnwrap(browser.active)
            XCTAssertTrue(blank.isBlank)
            browser.open(try XCTUnwrap(PastedLinks("https://127.0.0.1:9/a https://127.0.0.1:9/b")))
            XCTAssertEqual(browser.tabs.count, 3)
            XCTAssertEqual(browser.activeID, blank.id)
            XCTAssertEqual(browser.tabs.last?.address?.path, "/b")
        }
    }

    func testPrivateFromAPrivateWindow() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord(), privately: true)
        defer { browser.closeAll() }
        browser.open(try XCTUnwrap(PastedLinks("https://127.0.0.1:9/a https://127.0.0.1:9/b https://127.0.0.1:9/c")))
        XCTAssertTrue(browser.tabs.allSatisfy(\.shy))
        XCTAssertTrue(browser.tabs.suffix(2).allSatisfy(\.asleep))
        XCTAssertEqual(Set(browser.tabs.suffix(3).map { ObjectIdentifier($0.store) }).count, 1, "one sign-in for them all")
    }

    func testALinkAmongWordsSearchesAsBefore() throws {
        try withPage { browser, _ in
            browser.typed = "why is https://a.example/1 slow"
            XCTAssertFalse(browser.offers.contains { $0.links != nil })
            XCTAssertFalse(browser.takesLinks())
        }
    }

    private func withPage(_ body: (Browser, Tab) throws -> Void) throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let page = try XCTUnwrap(browser.tabs.first)
        page.restore(url: URL(string: "about:blank#page")!, title: "Page")
        browser.edit()
        try body(browser, page)
    }
}
