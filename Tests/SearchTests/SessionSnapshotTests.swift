import AppKit
import XCTest
@testable import Search

/// What a save writes of a row (Browser.session): the pages on screen and
/// the groups still in use are worked out once a save rather than once a
/// tab and once a group, and the file is the one it always was.
@MainActor
final class SessionSnapshotTests: XCTestCase {
    private var browser: Browser!
    private var made: [Tab] = []
    private var kept: (splits: Bool, groups: Bool, mirrors: Bool)?
    private let old = Date(timeIntervalSinceReferenceDate: 1234)

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        kept = (prefs.splitView, prefs.usesTabGroups, prefs.mirrorsTabs)
        prefs.splitView = true
        prefs.usesTabGroups = false
        prefs.mirrorsTabs = false
    }

    override func tearDown() async throws {
        browser.closeAll()
        made.forEach { $0.close() }
        made = []
        if let kept { (browser.prefs.splitView, browser.prefs.usesTabGroups, browser.prefs.mirrorsTabs) = kept }
        browser = nil
    }

    private func page(_ name: String, in group: TabGroup? = nil, shy: Bool = false) -> Tab {
        let tab = Tab(shy: shy)
        tab.restore(url: URL(string: "https://example.org/\(name)")!, title: name)
        tab.groupID = group?.id
        tab.touch(at: old, looked: false)
        made.append(tab)
        return tab
    }

    /// Pins, a group inside another, a split, a private page and a tab out
    /// in a small window, as the version before wrote them.
    func testARowIsWrittenAsItAlwaysWas() throws {
        let work = TabGroup(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A0")!, name: "Work", collapsed: true, colour: 3)
        let gone = TabGroup(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B0")!, name: "Private", collapsed: false)
        let trip = TabGroup(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C0")!, name: "Trip", collapsed: false, parent: work.id)
        let square = page("mail"), row = page("notes")
        square.pin = "M"
        square.home = square.address
        square.pinID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")
        row.pin = "N"
        row.home = row.address
        row.pinID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")
        row.listed = true
        row.touch(at: old)
        let left = page("left", in: work), right = page("right", in: work)
        let inner = page("inner", in: trip), secret = page("secret", in: gone, shy: true)
        let front = page("front"), small = page("small")
        front.name = "Named"
        let split = TabSplit(tabs: [left.id, right.id], sizes: [0.6, 0.4], focused: right.id)
        let tabs = [square, row, left, right, inner, secret, front]
        browser.showRow(tabs, active: front.id, splits: [split])

        let before = Date()
        var shape = browser.session(tabs, active: front.id, groups: [work, gone, trip], splits: [split], aside: [small])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(shape.tabs[5].touched), before, "the page on screen is being looked at now")
        shape.tabs[5].touched = old

        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(shape)) as? NSDictionary
        let as0614 = """
        {"active":5,
         "tabs":[
          {"url":"https://example.org/mail","title":"mail","pin":"M","home":"https://example.org/mail","pinID":"00000000-0000-0000-0000-000000000001","touched":1234,"muted":false,"unseen":true},
          {"url":"https://example.org/notes","title":"notes","pin":"N","home":"https://example.org/notes","pinID":"00000000-0000-0000-0000-000000000002","touched":1234,"listed":true,"muted":false},
          {"url":"https://example.org/left","title":"left","groupID":"00000000-0000-0000-0000-0000000000A0","touched":1234,"muted":false},
          {"url":"https://example.org/right","title":"right","groupID":"00000000-0000-0000-0000-0000000000A0","touched":1234,"muted":false},
          {"url":"https://example.org/inner","title":"inner","groupID":"00000000-0000-0000-0000-0000000000C0","touched":1234,"muted":false},
          {"url":"https://example.org/front","title":"front","name":"Named","touched":1234,"muted":false},
          {"url":"https://example.org/small","title":"small","touched":1234,"muted":false,"lifted":"\(small.id.uuidString)"}],
         "groups":[
          {"id":"00000000-0000-0000-0000-0000000000A0","name":"Work","collapsed":true,"colour":3},
          {"id":"00000000-0000-0000-0000-0000000000C0","name":"Trip","collapsed":false,"parent":"00000000-0000-0000-0000-0000000000A0"}],
         "splits":[{"tabs":[2,3],"axis":"horizontal","sizes":[0.6,0.4],"focused":3}]}
        """
        XCTAssertEqual(written, try JSONSerialization.jsonObject(with: Data(as0614.utf8)) as? NSDictionary)
    }

    /// No list of groups isn't an empty one: a row written without either.
    func testNoGroupsAndNoneInUseAreToldApart() {
        let tab = page("a")
        XCTAssertNil(browser.session([tab], active: tab.id).groups)
        XCTAssertEqual(browser.session([tab], active: tab.id, groups: []).groups, [])
        XCTAssertEqual(browser.session([tab], active: tab.id, groups: [TabGroup(id: UUID(), name: "Empty", collapsed: false)]).groups, [])
    }

    /// Both pages of the split on screen count as looked at now, a page
    /// beside them doesn't, nor does the page in front in another space.
    func testOnlyPagesOnScreenAreLookedAtNow() throws {
        let tabs = [page("left"), page("right"), page("other")]
        let split = TabSplit(left: tabs[0].id, right: tabs[1].id)
        browser.showRow(tabs, active: tabs[1].id, splits: [split])
        let before = Date()
        let shape = browser.session(tabs, active: tabs[1].id, splits: [split])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(shape.tabs[0].touched), before)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(shape.tabs[1].touched), before)
        XCTAssertNotEqual(shape.tabs[2].touched.map { $0 >= before }, true)

        let away = page("away")
        away.pin = "A"
        let parked = browser.session([away], active: away.id)
        XCTAssertEqual(parked.tabs.first?.touched, old)
        XCTAssertEqual(parked.tabs.first?.unseen, true, "in front there, but not on screen: still never looked at")
    }
}
