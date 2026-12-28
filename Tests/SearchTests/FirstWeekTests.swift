import XCTest
@testable import Search

/// The one line under ⌘T's places in a new Lun's first week: who sees it,
/// which, how often, and that it is gone once it has been used or told to
/// go (FirstWeek.swift).
@MainActor
final class FirstWeekTests: XCTestCase {
    private var store: UserDefaults!
    /// One for the whole class, emptied before each test: every name keeps a
    /// place in macOS's settings service.
    private let suite = "first-week"
    /// The clock the week runs by, moved on by hand.
    private var clock = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var calendar = Calendar(identifier: .gregorian)

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Oslo"))
        // Ten in the morning, so an hour more is still the same day.
        clock = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10)))
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    private func week() -> FirstWeek { FirstWeek(store: store, calendar: calendar, now: { self.clock }) }
    private func later(days: Double = 0, hours: Double = 0) { clock += days * 86_400 + hours * 3_600 }

    /// An install from before the welcome, or from before this: no first
    /// day is kept, so nothing is ever said, and nothing is written down.
    func testAnInstallFromBeforeNeverSeesIt() {
        let week = week()
        XCTAssertNil(week.since)
        XCTAssertFalse(week.running)
        XCTAssertNil(week.today { _ in true })
        week.used(.peek)
        XCTAssertNil(store.object(forKey: FirstWeek.doneKey))
        XCTAssertNil(store.object(forKey: FirstWeek.todayKey))
    }

    func testTheWeekStartsOnceAndIsSevenDays() {
        let week = week()
        week.begin()
        let start = clock
        XCTAssertNotNil(week.today { _ in true })
        later(days: 3)
        week.begin()
        XCTAssertEqual(week.since, start, "the welcome seen again starts nothing over")
        later(days: 3.9)
        XCTAssertNotNil(week.today { _ in true })
        later(days: 0.2)
        XCTAssertFalse(week.running)
        XCTAssertNil(week.today { _ in true })
        // Nothing is noted after it either.
        week.used(.fold)
        XCTAssertTrue(week.done.isEmpty)
    }

    func testOneADayAndTheSameOneAllDay() {
        let week = week()
        week.begin()
        XCTAssertEqual(week.today { _ in true }, .groups)
        later(hours: 5)
        XCTAssertEqual(week.today { _ in true }, .groups)
        XCTAssertNil(week.today { $0 != .groups }, "nothing to do it with here, and no other today")
        XCTAssertEqual(self.week().today { _ in true }, .groups, "after a relaunch too")
        later(days: 1)
        XCTAssertEqual(week.today { _ in true }, .boost)
    }

    func testAllFiveComeUpAndThoseLeftComeRoundAgain() {
        let week = week()
        week.begin()
        var said: [FirstWeek.Tip?] = []
        for _ in 0..<7 {
            said.append(week.today { _ in true })
            later(days: 1)
        }
        XCTAssertEqual(said, [.groups, .boost, .peek, .split, .fold, .groups, .boost])
    }

    func testUsedOrDroppedItIsGoneForGood() {
        let week = week()
        week.begin()
        XCTAssertEqual(week.today { _ in true }, .groups)
        week.used(.groups)
        XCTAssertNil(week.today { _ in true }, "nothing takes its place the same day")
        // One used before it was ever said is never said.
        week.used(.boost)
        later(days: 1)
        XCTAssertEqual(week.today { _ in true }, .peek)
        later(days: 1)
        XCTAssertEqual(week.today { _ in true }, .split)
        XCTAssertEqual(store.stringArray(forKey: FirstWeek.doneKey), ["boost", "groups"])
        XCTAssertEqual(self.week().done, ["boost", "groups"])
    }

    /// Only what could be done on the page in front: the first that can be
    /// is the day's.
    func testTheDaysLineIsOneThatCanBeDoneHere() {
        let week = week()
        week.begin()
        XCTAssertNil(week.today { _ in false })
        XCTAssertEqual(week.today { $0 == .peek || $0 == .fold }, .peek)
    }

    /// Each says how, and the ones a menu command does have its key as it
    /// stands now.
    func testTheKeyIsTheCommandsOwn() throws {
        for tip in FirstWeek.Tip.allCases {
            XCTAssertFalse(tip.words.isEmpty || tip.how.isEmpty)
            XCTAssertLessThanOrEqual(tip.words.count, 44, tip.words)
            if let id = tip.command { XCTAssertNotNil(Command.named(id), id) }
        }
        let shortcuts = ShortcutStore.shared
        XCTAssertEqual(FirstWeek.Tip.fold.how, shortcuts.display("view.fold"))
        XCTAssertEqual(FirstWeek.Tip.boost.how, shortcuts.display("view.style"))
        XCTAssertEqual(FirstWeek.Tip.peek.spoken, "Look at a link without leaving the page. Shift-click it")
        XCTAssertEqual(FirstWeek.Tip.split.spoken, "See two pages side by side. Option-click a tab")
    }

    /// Never a row: Return, the arrow keys and what is typed have nothing to
    /// do with it.
    func testItIsNoRowOfTheList() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.typing.tip = .peek
        browser.typed = "e"
        XCTAssertNil(browser.typing.tip, "anything typed, and it is gone")
        browser.typed = ""
        XCTAssertFalse(browser.offers.contains { $0.key == FirstWeek.Tip.peek.words })
        XCTAssertFalse(Browser.takes(.peek), "a click on the line has no link to look at")
        XCTAssertTrue(FirstWeek.Tip.allCases.filter { $0 != .peek }.allSatisfy { Browser.takes($0) })
    }

    /// Where each feature starts is what says it has been used.
    func testUsingItIsWhatEndsIt() {
        let week = FirstWeek.shared
        week.forget()
        week.begin()
        defer { week.forget() }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        XCTAssertFalse(week.done.contains("fold"))
        browser.toggleFold()
        browser.toggleFold()
        XCTAssertTrue(week.done.contains("fold"))
        let tab = browser.benchOpen(URL(string: "about:blank")!)
        browser.addTabGroup(containing: tab)
        XCTAssertTrue(week.done.contains("groups"))
        XCTAssertFalse(week.done.contains("peek"))
    }
}
