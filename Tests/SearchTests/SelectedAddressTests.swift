import AppKit
import WebKit
import XCTest
@testable import Search

/// Go to a selected address (GoToSelection.swift): which selections are a
/// place to go, what the item says and where it goes in the menu.
@MainActor
final class SelectedAddressTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func go(_ text: String) -> String? { SelectedAddress.url(in: text)?.absoluteString }

    func testAnAddressSelectedWhole() {
        for (text, address) in [
            ("example.com", "https://example.com"),
            ("  www.example.com/docs?x=1 \n", "https://www.example.com/docs?x=1"),
            ("http://example.com/a", "http://example.com/a"),
            ("example.com:8080", "https://example.com:8080"),
            ("example.com?x=1", "https://example.com?x=1"),
            ("localhost:3000/x", "http://localhost:3000/x"),
            ("192.168.1.1", "http://192.168.1.1"),
            ("printer.local", "http://printer.local"),
            // What macOS doesn't know for a site, written as one.
            ("linear.app", "https://linear.app"),
            ("web.dev", "https://web.dev"),
            ("made-up.design/work", "https://made-up.design/work"),
            ("https://made-up.design", "https://made-up.design"),
        ] {
            XCTAssertEqual(go(text), address, text)
        }
    }

    func testWhatASentencePutsAroundItGoes() {
        for (text, address) in [
            ("example.com.", "https://example.com"),
            ("(example.com),", "https://example.com"),
            ("\u{201C}example.com/docs\u{201D}.", "https://example.com/docs"),
            ("\u{AB}\u{A0}example.com/docs\u{A0}\u{BB}", "https://example.com/docs"),
            ("`example.com/docs`", "https://example.com/docs"),
            ("<https://example.com/a>", "https://example.com/a"),
            ("example.com/docs?", "https://example.com/docs"),
            ("en.wikipedia.org/wiki/Swift_(language)", "https://en.wikipedia.org/wiki/Swift_(language)"),
            ("(en.wikipedia.org/wiki/Swift_(language))", "https://en.wikipedia.org/wiki/Swift_(language)"),
        ] {
            XCTAssertEqual(go(text), address, text)
        }
    }

    func testAnAddressBrokenOverLines() {
        XCTAssertEqual(go("example.com/a-very-\nlong-path"), "https://example.com/a-very-long-path")
        XCTAssertEqual(go("https://example.com/docs\n/guide"), "https://example.com/docs/guide")
        XCTAssertNil(go("example.com/docs\nDownload"), "a line that merely follows is no part of it")
        XCTAssertNil(go("example.com\nexample.org"), "two addresses")
        XCTAssertNil(go("example.com/\nexample.org/"), "two addresses, whatever they end with")
    }

    func testNothingToGoTo() {
        for text in [
            "", "...", "()", "todo", "hello world", "See example.com/docs for more", "example.com or example.org",
            // Files, code and versions, which the address field would take.
            "v1.2.3", "1.2.3.4", "file.swift", "README.md", "Node.js", "main.py:42", "History.swift:968", "index.html",
            "list.map", "self.app.run()", "Safari.app",
            // Not the web, or not only an address.
            "foo@bar.com", "mailto:foo@bar.com", "javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi",
            "https://bank.example@evil.example/", "https://user:secret@example.com/",
            // Cut short where it was shown.
            "example.com/a-very-lo\u{2026}", "example.com/a-very-lo...",
            "https://example.com/" + String(repeating: "a", count: SelectedAddress.longest),
        ] {
            XCTAssertNil(go(text), text)
        }
    }

    func testTheItemsName() throws {
        func title(_ text: String) throws -> String { SelectedAddress.title(for: try XCTUnwrap(SelectedAddress.url(in: text))) }
        XCTAssertEqual(try title("https://example.com/"), "Go to example.com")
        XCTAssertEqual(try title("example.com/docs"), "Go to example.com/docs")
        XCTAssertEqual(try title("http://example.com/docs"), "Go to http://example.com/docs", "a page that isn't secure says so, as in the field")
        XCTAssertEqual(try title("localhost:3000"), "Go to localhost:3000")
        let long = try title("example.com/" + String(repeating: "a", count: 80) + "/last")
        XCTAssertEqual(long.count, "Go to ".count + 40)
        XCTAssertTrue(long.hasPrefix("Go to example.com/a") && long.contains("\u{2026}") && long.hasSuffix("a/last"), long)
    }

    private func menu(_ ids: [String]) -> NSMenu {
        let menu = NSMenu()
        for id in ids {
            let item = NSMenuItem(title: id, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(id)
            menu.addItem(item)
        }
        return menu
    }

    func testItGoesRightAboveSearchWith() {
        _ = NSApplication.shared
        let page = PageView(frame: .zero, configuration: WKWebViewConfiguration())
        var gone: [URL] = []
        page.onGoTo = { gone.append($0) }
        let items = ["WKMenuItemIdentifierLookUp", "WKMenuItemIdentifierSearchWeb", "WKMenuItemIdentifierCopy"]

        page.told = ("example.com", Date())
        let shown = menu(items)
        page.addGoTo(to: shown)
        XCTAssertEqual(shown.items.map(\.title), [items[0], "Go to example.com", items[1], items[2]])
        shown.performActionForItem(at: 1)
        XCTAssertEqual(gone.map(\.absoluteString), ["https://example.com"])

        // Told once, for one menu.
        let next = menu(items)
        page.addGoTo(to: next)
        XCTAssertEqual(next.items.map(\.title), items)

        // An earlier right-click's, or a menu that isn't a selection's.
        page.told = ("example.com", Date(timeIntervalSinceNow: -5))
        page.addGoTo(to: next)
        page.told = ("example.com", Date())
        let link = menu(["WKMenuItemIdentifierCopyLink"])
        page.addGoTo(to: link)
        XCTAssertEqual(next.items.count, items.count)
        XCTAssertEqual(link.items.count, 1)
    }
}
