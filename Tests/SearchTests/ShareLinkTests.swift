import XCTest
@testable import Search

/// Share (#349): what a tab's Share sends, and File › Share…'s key.
@MainActor
final class ShareLinkTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Store.settings.removeObject(forKey: "shortcuts")
    }

    private func tab(_ address: String) -> Search.Tab {
        let tab = Search.Tab()
        tab.restore(url: URL(string: address)!, title: "A page")
        return tab
    }

    func testAPageOnTheWebSharesItsAddress() {
        for address in ["https://example.com/tides?day=2", "http://example.com/", "HTTPS://example.com/journal"] {
            XCTAssertEqual(tab(address).shareLink, URL(string: address), address)
        }
    }

    func testNothingElseIsShared() {
        XCTAssertNil(Search.Tab().shareLink, "an empty tab")
        for address in ["file:///Users/someone/notes.html", "data:text/html,hello", "blob:https://example.com/1234", "about:blank"] {
            XCTAssertNil(tab(address).shareLink, address)
        }
    }

    func testShareIsShiftCommandIAndNothingElseIs() throws {
        let key = KeyCombo("i", shift: true)
        let share = try XCTUnwrap(Command.named("file.share"))
        XCTAssertEqual(share.defaultKey, key)
        XCTAssertEqual(Command.all.filter { $0.defaultKey == key }.map(\.id), ["file.share"])
    }
}
