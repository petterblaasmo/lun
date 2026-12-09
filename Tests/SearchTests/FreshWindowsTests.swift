import XCTest
@testable import Search

/// A fresh start keeps every window's groups (#1368): windows.json is cut
/// down as the first window's files are, not to its first line.
@MainActor
final class FreshWindowsTests: XCTestCase {
    private func entry(_ url: String, group: UUID? = nil, pin: String? = nil, name: String? = nil) -> Session.Entry {
        Session.Entry(url: url, title: url, pin: pin, name: name, home: nil, groupID: group)
    }

    private func window(_ tabs: [Session.Entry], groups: [TabGroup] = []) -> WindowRecord {
        var record = WindowRecord()
        record.rows[Space.firstID.uuidString] = Session.Shape(tabs: tabs, active: tabs.count - 1, groups: groups.isEmpty ? nil : groups)
        return record
    }

    func testASecondWindowKeepsItsGroupAndLosesItsLooseTab() {
        let group = TabGroup(id: UUID(), name: "Work", collapsed: false)
        let first = window([entry("https://one.example/")])
        let second = window([entry("https://a.example/", group: group.id), entry("https://b.example/", group: group.id),
                             entry("https://loose.example/")], groups: [group])

        let left = Browsers.fresh([first, second])

        XCTAssertEqual(left.map(\.id), [first.id, second.id], "both windows stay")
        let row = left[1].rows[Space.firstID.uuidString]
        XCTAssertEqual(row?.tabs.map(\.url), ["https://a.example/", "https://b.example/"])
        XCTAssertEqual(row?.groups?.map(\.name), ["Work"])
        XCTAssertEqual(row?.active, -1, "a New Tab in front")
    }

    func testAWindowWithOnlyLooseTabsOrPinsGoes() {
        let group = TabGroup(id: UUID(), name: "Kept", collapsed: true)
        let first = window([entry("https://one.example/")])
        let loose = window([entry("https://loose.example/"), entry("https://pinned.example/", pin: "P")])
        let named = window([entry("https://named.example/", name: "Mine")])
        let grouped = window([entry("https://g.example/", group: group.id)], groups: [group])

        let left = Browsers.fresh([first, loose, named, grouped])

        XCTAssertEqual(left.map(\.id), [first.id, named.id, grouped.id])
        XCTAssertEqual(left[0].rows[Space.firstID.uuidString]?.tabs.count, 0, "the first window stays, emptied")
    }
}
