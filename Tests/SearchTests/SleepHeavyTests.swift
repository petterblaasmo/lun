import AppKit
import WebKit
import XCTest
@testable import Search

/// A page holding a great deal of memory waits five minutes to sleep rather
/// than the wait chosen; memory short, every tab waits the pressure's for as
/// long as it lasts, and the heaviest go first. A page an agent left signed
/// in as you sleeps as a tab out of sight does.
@MainActor
final class SleepHeavyTests: XCTestCase {
    private var browser: Browser!
    /// Over the line on any Mac CI has, and an ordinary page.
    private static let much: UInt64 = 12 << 30
    private static let little: UInt64 = 100 << 20

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
    }

    override func tearDown() {
        Heavy.weighs = nil
        for done in AgentDone.shared.dones(in: browser) { AgentDone.shared.close(done) }
        browser.closeAll()
        browser = nil
    }

    /// A page out of sight, last looked at `minutes` ago.
    private func tab(_ url: String, leftFor minutes: Double) -> Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        tab.setAddressOptimistically(URL(string: url)!)
        _ = tab.web
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        tab.touch(at: Date().addingTimeInterval(-minutes * 60))
        return tab
    }

    func testTheWaitIsTheShortestOfThePaceThePressureAndTheWeight() {
        let normal = SleepPace.normal.wait
        XCTAssertEqual(Browser.sleepWait(chosen: normal, pressure: .normal, heavy: false), normal)
        XCTAssertEqual(Browser.sleepWait(chosen: normal, pressure: .normal, heavy: true), Heavy.wait)
        XCTAssertEqual(Browser.sleepWait(chosen: normal, pressure: .warning, heavy: false), 5 * 60)
        XCTAssertEqual(Browser.sleepWait(chosen: normal, pressure: .critical, heavy: false), 0)
        XCTAssertEqual(Browser.sleepWait(chosen: normal, pressure: .critical, heavy: true), 0)
        // A wait already shorter, as the bench sets, stays.
        XCTAssertEqual(Browser.sleepWait(chosen: 2, pressure: .warning, heavy: true), 2)
    }

    func testHeavyIsATwelfthOfTheMacAndNeverUnderAGigabyte() {
        let gigabyte: UInt64 = 1 << 30
        XCTAssertEqual(Heavy.line(memory: 8 * gigabyte), gigabyte)
        XCTAssertEqual(Heavy.line(memory: 24 * gigabyte), 2 * gigabyte)
        XCTAssertEqual(Heavy.line(memory: 64 * gigabyte), 64 * gigabyte / 12)
    }

    func testAProcessIsWeighed() throws {
        XCTAssertGreaterThan(try XCTUnwrap(Heavy.footprint(getpid())), 1 << 20)
        XCTAssertEqual(Pressure(rawValue: 2), .warning)
        XCTAssertNil(Pressure.normal.wait)
    }

    func testAHeavyTabSleepsSoonerAndFirstWhenMemoryIsShort() {
        let light = tab("https://example.com/light", leftFor: 8)
        let heavy = tab("https://example.com/heavy", leftFor: 6)
        Heavy.weighs = { $0 === heavy ? Self.much : Self.little }

        // Memory to spare: only the heavy one is past its wait.
        let spare = browser.idleTabs(pressure: .normal)
        XCTAssertEqual(spare.map { $0.tab.id }, [heavy.id])
        XCTAssertEqual(spare.first?.wait, Heavy.wait)

        // A warning, for as long as it lasts: both, the heavy one first
        // though the light one was left longer.
        XCTAssertEqual(browser.idleTabs(pressure: .warning).map { $0.tab.id }, [heavy.id, light.id])

        // Looked at a moment ago: a warning leaves it, critical doesn't.
        heavy.touch()
        XCTAssertEqual(browser.idleTabs(pressure: .warning).map { $0.tab.id }, [light.id])
        XCTAssertEqual(browser.idleTabs(pressure: .critical).map { $0.tab.id }, [heavy.id, light.id])

        // Nothing to tell them apart by weight: the one left longest first.
        Heavy.weighs = { _ in Self.little }
        heavy.touch(at: Date().addingTimeInterval(-6 * 60))
        XCTAssertEqual(browser.idleTabs(pressure: .warning).map { $0.tab.id }, [light.id, heavy.id])
    }

    func testAPageAnAgentLeftSleepsAsATabOutOfSightDoes() throws {
        let page = browser.openAgentPage(try XCTUnwrap(URL(string: "https://example.com/left")),
                                         store: .nonPersistent(), load: false)
        page.setAddressOptimistically(try XCTUnwrap(URL(string: "https://example.com/left")))
        _ = page.web
        page.asYou = true
        Heavy.weighs = { _ in Self.little }

        // Its agent still here: never.
        XCTAssertEqual(browser.awake(because: page), "a bench tab")
        XCTAssertTrue(browser.idleTabs(within: 0).isEmpty)

        AgentDone.shared.finished(client: "Claude Code", pages: [page], in: browser, summary: AgentSummary(LabSteps()))
        XCTAssertTrue(browser.leftByAgent(page))
        XCTAssertNil(browser.awake(because: page))
        XCTAssertEqual(browser.idleTabs(within: 0).map { $0.tab.id }, [page.id])

        // By the clock, from when it was left.
        page.touch(looked: false)
        XCTAssertTrue(browser.idleTabs(pressure: .normal).isEmpty)
        page.touch(at: Date().addingTimeInterval(-40 * 60), looked: false)
        XCTAssertEqual(browser.idleTabs(pressure: .normal).map { $0.tab.id }, [page.id])
    }
}
