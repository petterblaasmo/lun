import AppKit
import XCTest
@testable import Search

/// What ⌘T's floating field was left with comes back at the next ⌘T, but
/// words typed over a private page never come back over a regular one
/// (upstream Search #2771, #1752). No window is shown.
@MainActor
final class LaunchDraftTests: XCTestCase {
    private var browser: Browser!
    private var floating = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        floating = browser.prefs.floatingNewTab
        browser.prefs.floatingNewTab = true
    }

    override func tearDown() async throws {
        browser.prefs.floatingNewTab = floating
        browser.closeAll()
        browser = nil
    }

    private func page(_ name: String, shy: Bool = false) -> Tab {
        let tab = shy ? Tab(shy: true) : Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "https://\(name).example/")!, title: name)
        return tab
    }

    private func leave(_ words: String, over tab: Tab) {
        browser.select(tab)
        browser.launch()
        XCTAssertTrue(browser.launching)
        browser.typed = words
        browser.dismiss()
        XCTAssertFalse(browser.launching)
    }

    func testWordsFromAPrivatePageDoNotReachARegularOne() {
        let secret = page("secret", shy: true), regular = page("regular")
        browser.showRow([secret, regular], active: secret.id)
        leave("a private matter", over: secret)
        browser.select(regular)
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertEqual(browser.typed, "")
        // Nor later, back over the private page: they are let go of.
        browser.dismiss()
        browser.select(secret)
        browser.launch()
        XCTAssertEqual(browser.typed, "")
    }

    func testWordsComeBackOverPrivatePagesAndFromRegularOnes() {
        let secret = page("secret", shy: true), regular = page("regular"), other = page("other")
        browser.showRow([secret, regular, other], active: secret.id)
        leave("a private matter", over: secret)
        browser.launch()
        XCTAssertEqual(browser.typed, "a private matter")
        browser.typed = ""
        browser.dismiss()
        leave("swift actors", over: regular)
        browser.select(other)
        browser.launch()
        XCTAssertEqual(browser.typed, "swift actors")
    }
}
