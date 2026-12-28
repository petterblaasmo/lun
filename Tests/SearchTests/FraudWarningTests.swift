import AppKit
import WebKit
import XCTest
@testable import Search

/// Go Back in WebKit's warning about a fraudulent site, on a page with
/// nothing before it: WebKit only takes the warning away and shows the page
/// it warned about, so Lun closes what holds the page instead. The warning
/// is WebKit's own, put up without a network through the call its tests use.
@MainActor
final class FraudWarningTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.closeAll()
    }

    override func tearDown() {
        browser?.closeAll()
        browser = nil
        super.tearDown()
    }

    /// WebKit's warning over `web`; `answered` hears what it was told.
    private func warn(_ web: WKWebView, answered: @escaping (Bool) -> Void = { _ in }) throws {
        let show = NSSelectorFromString("_showWarningViewWithTitle:warning:details:completionHandler:")
        try XCTSkipUnless(web.responds(to: show), "this WebKit has no way to put its warning up")
        typealias Show = @convention(c) (AnyObject, Selector, NSString, NSString, NSAttributedString,
                                         @escaping @convention(block) (Bool) -> Void) -> Void
        unsafeBitCast(web.method(for: show), to: Show.self)(web, show, "Warning", "Made up for a test", NSAttributedString(), answered)
    }

    private func isUp(_ web: WKWebView) -> Bool { FraudWarning.goBack(in: web) != nil || button(web) != nil }

    /// The button once Lun has taken its press over.
    private func button(_ view: NSView) -> NSButton? {
        for each in view.subviews {
            if let button = each as? NSButton, button.target is FraudWarning.Press { return button }
            if let found = button(each) { return found }
        }
        return nil
    }

    private func tab(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    /// The premise: WebKit's button is where Lun looks for it.
    func testFindsWebKitsButton() throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertNil(FraudWarning.goBack(in: web))
        try warn(web)
        XCTAssertNotNil(FraudWarning.goBack(in: web))
    }

    /// With nothing before the page, the press goes to Lun alone: WebKit
    /// isn't told, so the page isn't uncovered first.
    func testNothingBeforeThePageLeavesIt() throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        var told: [Bool] = [], left = 0
        try warn(web) { told.append($0) }
        FraudWarning.shown(over: web) { _ in left += 1 }
        let press = try XCTUnwrap(button(web))
        press.performClick(nil)
        XCTAssertEqual(left, 1)
        XCTAssertEqual(told, [])
        XCTAssertTrue(isUp(web), "the warning still covers the page")
    }

    /// With a page before it, the press is WebKit's, as it was.
    func testAPageBeforeItIsWebKitsToGoBackTo() throws {
        final class Been: WKWebView { override var canGoBack: Bool { true } }
        let web = Been(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: WKWebViewConfiguration())
        var told: [Bool] = [], left = 0
        try warn(web) { told.append($0) }
        FraudWarning.shown(over: web) { _ in left += 1 }
        try XCTUnwrap(button(web)).performClick(nil)
        XCTAssertEqual(left, 0)
        XCTAssertEqual(told, [false])
    }

    /// The tab goes, and you are on the one you were on before.
    func testGoBackClosesTheTab() throws {
        let (a, b, bad) = (tab("A"), tab("B"), tab("Bad"))
        browser.showRow([a, b, bad], active: bad.id)
        browser.select(a)
        browser.select(bad)
        let web = try XCTUnwrap(bad.built)
        try warn(web)
        browser.webViewDidShowSafeBrowsingWarning(web)
        try XCTUnwrap(button(web)).performClick(nil)
        XCTAssertFalse(browser.tabs.contains { $0 === bad })
        XCTAssertEqual(browser.activeID, a.id)
    }

    /// No warning up: nothing is touched.
    func testNoWarningIsLeftAlone() {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        FraudWarning.shown(over: web) { _ in XCTFail("nothing was pressed") }
        XCTAssertNil(button(web))
    }
}
