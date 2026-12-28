import AppKit
import XCTest
@testable import Search

/// "new doc", "new issue" from the address field (NewDocuments.swift).
@MainActor
final class NewDocumentsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func withBrowser(been addresses: [String], _ body: (Browser) throws -> Void) rethrows {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let saved = browser.prefs.commandBar
        defer {
            browser.prefs.commandBar = saved
            browser.history.forget()
            browser.closeAll()
        }
        browser.prefs.commandBar = true
        browser.history.forget()
        for address in addresses { browser.history.record(URL(string: address)!, title: "A Page") }
        try body(browser)
    }

    private func document(_ words: String) -> AddressCommand {
        .document(NewDocument.all.first { $0.words == words }!)
    }

    func testOnlyWhereYouHaveBeen() {
        withBrowser(been: []) { browser in
            for new in NewDocument.all {
                XCTAssertNil(AddressCommand.matching(new.words, in: browser), new.words)
                XCTAssertFalse(browser.placeOffers(for: new.words).offers.contains { $0.newDocument != nil }, new.words)
            }
        }
        withBrowser(been: ["https://docs.google.com/document/d/1/edit", "https://www.figma.com/files"]) { browser in
            for words in ["new doc", "new sheet", "new slides", "new form", "new design"] {
                XCTAssertEqual(AddressCommand.matching(words, in: browser), document(words))
            }
            for words in ["new repo", "new gist", "new issue", "new page", "new event", "new meeting"] {
                XCTAssertNil(AddressCommand.matching(words, in: browser), words)
            }
        }
    }

    func testWholeWordsAreOnTopAndSayWhere() {
        withBrowser(been: ["https://linear.app/acme/inbox"]) { browser in
            let offers = browser.placeOffers(for: "New Issue").offers
            XCTAssertEqual(offers.first?.kind, .command(document("new issue")))
            XCTAssertEqual(offers.first?.key, "New Issue")
            XCTAssertEqual(offers.first?.newDocument?.service, "Linear")
            XCTAssertEqual(offers.first?.url.absoluteString, "https://linear.new")
            XCTAssertEqual(offers.filter { $0.newDocument != nil }.count, 1, "not offered again lower down")
        }
    }

    func testPartOfTheWordsIsOnlyOfferedLower() {
        withBrowser(been: ["https://docs.google.com/document/d/1/edit"]) { browser in
            for typed in ["new do", "document", "sheet", "spreads", "presentation"] {
                XCTAssertNil(AddressCommand.matching(typed, in: browser), typed)
                let offers = browser.placeOffers(for: typed).offers
                let at = offers.firstIndex { $0.newDocument != nil }
                XCTAssertNotNil(at, typed)
                XCTAssertGreaterThan(at ?? 0, 0, "\(typed): never the row Return takes")
            }
            // A search that starts with the words still searches.
            let offers = browser.placeOffers(for: "new document rules").offers
            XCTAssertEqual(offers.first?.kind, .search)
            XCTAssertFalse(offers.contains { $0.newDocument != nil })
        }
    }

    func testOffWithTheAddressBarCommands() {
        withBrowser(been: ["https://github.com/acme/site"]) { browser in
            browser.prefs.commandBar = false
            XCTAssertFalse(browser.placeOffers(for: "new repo").offers.contains { $0.newDocument != nil })
        }
    }

    /// With a place on this Mac that answers nobody for the service's own.
    func testReturnTakesItWhereAnAddressGoes() throws {
        try withBrowser(been: []) { browser in
            browser.newTab()
            let tab = try XCTUnwrap(browser.active)
            tab.restore(url: URL(string: "about:blank#page")!, title: "Acme")
            let new = NewDocument("new thing", "Here", "127.0.0.1:9/new", site: "127.0.0.1:9/", hosts: ["here.example"])
            let count = browser.tabs.count

            browser.typed = "new thing"
            browser.typing.offers = [.command(.document(new))]
            browser.submit(aside: true)
            XCTAssertEqual(browser.tabs.count, count + 1, "⌘Return: a tab of its own")
            XCTAssertEqual(browser.activeID, tab.id, "behind the page")
            XCTAssertEqual(browser.typed, "")

            browser.typed = "new thing"
            browser.typing.offers = [.command(.document(new))]
            browser.submit()
            XCTAssertEqual(browser.tabs.count, count + 1, "Return: in the tab in front")
            XCTAssertEqual(tab.address?.absoluteString, "https://127.0.0.1:9/new")
        }
    }

    func testAskingCostsNothingOnALongHistory() {
        withBrowser(been: []) { browser in
            for n in 0..<5000 { browser.history.record(URL(string: "https://site\(n).example/page")!, title: "Page \(n)") }
            let start = CACurrentMediaTime()
            for _ in 0..<1000 { _ = NewDocument.typed("new design", in: browser) }
            XCTAssertLessThan(CACurrentMediaTime() - start, 0.1, "a look in a set, not a walk")
        }
    }
}
