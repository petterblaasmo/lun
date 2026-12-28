import XCTest
@testable import Search

/// Extensions start one after another; the ones you would miss first go
/// first. With eight of them the last was ready seconds after the window,
/// and that could be the password manager.
@available(macOS 15.4, *)
final class ExtensionStartOrderTests: XCTestCase {
    private func item(_ id: String, pinned: Bool? = nil) -> Installed {
        Installed(id: id, name: id, version: "1", enabled: true, fromStore: true, permissions: [], pinned: pinned)
    }

    private func order(_ items: [Installed], managers: Set<String> = [], here: Set<String> = []) -> [String] {
        Extensions.wantedFirst(items, managers: managers, here: here).map(\.id)
    }

    func testAsInstalledWhenNothingSetsThemApart() {
        XCTAssertEqual(order([item("a"), item("b"), item("c")]), ["a", "b", "c"])
        XCTAssertEqual(order(["a", "b", "c"].map { item($0, pinned: true) }), ["a", "b", "c"])
        XCTAssertEqual(order([]), [])
    }

    func testManagersThenThisPageThenButtonsThenTheRest() {
        let items = [item("rest"), item("off", pinned: false), item("button", pinned: true), item("page"), item("manager"), item("button 2", pinned: true)]
        XCTAssertEqual(order(items, managers: ["manager"], here: ["page"]), ["manager", "page", "button", "button 2", "rest", "off"])
    }

    func testOneThatIsSeveralThingsGoesByTheFirst() {
        let items = [item("page", pinned: true), item("manager", pinned: true)]
        XCTAssertEqual(order(items, managers: ["manager"], here: ["page", "manager"]), ["manager", "page"])
    }
}
