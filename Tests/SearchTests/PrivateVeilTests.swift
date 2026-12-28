import AppKit
import WebKit
import XCTest
@testable import Search

/// What Hide Elements takes off a page in a private tab is off that page
/// only. It was kept by the tab, so the next thing taken off, on another
/// page, took the first page's names off there too (upstream Search #2593).
@MainActor
final class PrivateVeilTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    func testPicksEndWithTheirDocument() {
        let tab = Tab(shy: true)
        defer { tab.close() }
        tab.passingVeils.append(veil("#card"))
        XCTAssertTrue(tab.passingCSS.contains("#card"))
        tab.didCommit()
        XCTAssertTrue(tab.passingCSS.isEmpty)
        tab.passingVeils.append(veil("#info"))
        XCTAssertFalse(tab.passingCSS.contains("#card"))
        XCTAssertTrue(tab.passingCSS.contains("#info"))
    }

    /// On real pages, through the picker's own answer: another place in the
    /// same page keeps the pick, a reload and another page don't.
    func testThePickStaysOnItsOwnPage() async throws {
        let page = LocalPageServer.Page(type: "text/html", body: "<div id='card'>Card</div><div id='info'>Info</div>")
        let server = try LocalPageServer(["/one": page, "/two": page])
        defer { server.stop() }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = browser.benchOpen(server.url("/one"), shy: true)
        try await shown(tab, "/one", card: true, info: true)

        tab.onPick?(tab, veil("#card"))
        try await shown(tab, "/one", card: false, info: true)
        _ = try await tab.web.evaluateJavaScript("history.pushState({}, '', '/one/more'); location.hash = 'here'; true")
        tab.onPick?(tab, veil("#info"))
        try await shown(tab, "/one/more", card: false, info: false)
        XCTAssertEqual(tab.passingVeils.map(\.selector), ["#card", "#info"])

        tab.go(to: server.url("/two"))
        try await shown(tab, "/two", card: true, info: true)
        tab.onPick?(tab, veil("#info"))
        try await shown(tab, "/two", card: true, info: false)

        tab.reload()
        try await shown(tab, "/two", card: true, info: true)
        XCTAssertTrue(tab.passingVeils.isEmpty)
    }

    private func veil(_ selector: String) -> Veil {
        Veil(selector: selector, label: selector, date: Date())
    }

    private func shown(_ tab: Tab, _ path: String, card: Bool, info: Bool, line: UInt = #line) async throws {
        let wanted = "\(path) \(card) \(info)"
        var last = ""
        for _ in 0..<250 {
            last = try await tab.web.evaluateJavaScript("""
                (function () {
                  var on = function (id) {
                    var el = document.getElementById(id);
                    return !!el && getComputedStyle(el).display !== 'none';
                  };
                  return location.pathname + ' ' + on('card') + ' ' + on('info');
                })()
                """) as? String ?? ""
            if last == wanted { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("wanted \(wanted), the page has \(last)", line: line)
    }
}
