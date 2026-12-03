import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Search

/// Back and Forward open their page in a new tab with ⌘ held, as in Safari
/// and Chrome (#722): a ⌘-click on the button, the middle button, a ⌘-click
/// in its list, or a two-finger swipe with ⌘ held. Behind, or in front with
/// ⇧⌘, and the tab it came from stays where it was. No window is shown.
@MainActor
final class HistoryInNewTabTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    /// A tab at /second, with /first behind it and /third ahead.
    private func between() async throws -> (Browser, Search.Tab, () -> Void) {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let done = {
            browser.closeAll()
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: -1))
        }
        let tab = browser.open(try XCTUnwrap(URL(string: "about:blank")), foreground: true)
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        tab.web.loadHTMLString("<html><body><h1>Pages</h1></body></html>", baseURL: URL(string: "https://example.invalid/"))
        try await waitUntil("the page loaded") { tab.web.url?.host() == "example.invalid" && !tab.web.isLoading }
        for path in ["/first", "/second", "/third"] {
            _ = try await tab.web.evaluateJavaScript("history.pushState({}, '', '\(path)')")
        }
        try await waitUntil("at /third") { tab.web.url?.path == "/third" && tab.canGoBack }
        tab.back()
        try await waitUntil("at /second, both ways open") {
            tab.web.url?.path == "/second" && tab.canGoBack && tab.canGoForward
        }
        return (browser, tab, done)
    }

    private func others(_ browser: Browser, than tab: Search.Tab) -> [Search.Tab] {
        browser.tabs.filter { $0.id != tab.id }
    }

    func testCommandClickOpensTheStepInANewTab() async throws {
        let (browser, tab, done) = try await between()
        defer { done() }
        XCTAssertEqual(tab.stepURL(back: true)?.path, "/first")
        XCTAssertEqual(tab.stepURL(back: false)?.path, "/third")
        let count = browser.tabs.count

        // ⌘-click Back: /first behind, and this tab stays at /second.
        browser.stepClicked(back: true, from: tab, modifiers: .command)
        XCTAssertEqual(browser.tabs.count, count + 1)
        XCTAssertEqual(browser.activeID, tab.id, "⌘-click opens behind")
        XCTAssertEqual(tab.web.url?.path, "/second", "the tab clicked from stays where it was")
        XCTAssertTrue(others(browser, than: tab).contains { $0.address?.path == "/first" })

        // ⇧⌘-click Forward: /third in front.
        browser.stepClicked(back: false, from: tab, modifiers: [.command, .shift])
        XCTAssertEqual(browser.tabs.count, count + 2)
        XCTAssertNotEqual(browser.activeID, tab.id, "⇧⌘-click opens in front")
        XCTAssertEqual(browser.active?.address?.path, "/third")
        XCTAssertEqual(tab.web.url?.path, "/second")

        // A plain click still steps in place, and opens nothing.
        browser.select(tab)
        browser.stepClicked(back: true, from: tab, modifiers: [])
        try await waitUntil("stepped back in place") { tab.web.url?.path == "/first" }
        XCTAssertEqual(browser.tabs.count, count + 2)
    }

    func testCommandSwipeOpensThePageInANewTab() async throws {
        let (browser, tab, done) = try await between()
        let saved = Swipe.testing
        Swipe.testing = true
        defer {
            Swipe.testing = saved
            done()
        }
        let count = browser.tabs.count
        var marked = false
        let watching = tab.pulling.$pull.sink { if $0?.newTab == true { marked = true } }
        defer { watching.cancel() }

        try await swipe(tab.web, back: true, command: true)
        try await waitUntil("a tab opened") { browser.tabs.count == count + 1 }
        XCTAssertTrue(marked, "the disc said it would open a new tab")
        XCTAssertEqual(browser.activeID, tab.id, "behind, as a ⌘-click's")
        XCTAssertTrue(others(browser, than: tab).contains { $0.address?.path == "/first" })
        // Give a step in place time to happen, if one was wrongly coming.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(tab.web.url?.path, "/second", "the tab swiped on stays where it was")

        // Without ⌘ the same swipe steps back in place.
        try await swipe(tab.web, back: true, command: false)
        try await waitUntil("stepped back in place") { tab.web.url?.path == "/first" }
        XCTAssertEqual(browser.tabs.count, count + 1)
    }

    /// With ⌘ held the swipe's disc wears a +, so it is plain before letting
    /// go that the page opens in a new tab. LUN_PICTURES keeps the pictures.
    func testTheDiscSaysANewTabOpens() async throws {
        for dark in [false, true] {
            let plain = try await disc(newTab: false, dark: dark)
            let marked = try await disc(newTab: true, dark: dark)
            var changed = 0
            for x in 0..<plain.pixelsWide {
                for y in 0..<plain.pixelsHigh where plain.colorAt(x: x, y: y) != marked.colorAt(x: x, y: y) { changed += 1 }
            }
            XCTAssertGreaterThan(changed, 50, "the + is drawn (\(dark ? "dark" : "light"))")
        }
    }

    private func disc(newTab: Bool, dark: Bool) async throws -> NSBitmapImageRep {
        let pulling = Pulling()
        let size = NSSize(width: 200, height: 120)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: Swiping(pulling: pulling)
            .frame(width: size.width, height: size.height).background(Palette.ground))
        window.orderFrontRegardless()
        defer { window.contentView = nil; window.close() }
        pulling.pull = Pull(back: true, travel: 110, armed: true, going: false, newTab: newTab)
        // Past its coming in (Motion.dissolve) and the +'s (Motion.quick).
        try await Task.sleep(for: .milliseconds(600))
        let view = try XCTUnwrap(window.contentView)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            let name = "swipe-\(newTab ? "newtab" : "plain")-\(dark ? "dark" : "light").png"
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        return rep
    }

    /// Two fingers across the page, as the trackpad sends them, with ⌘ held
    /// or not. Slow enough that the page counts as having had its say.
    private func swipe(_ web: PageView, back: Bool, command: Bool) async throws {
        func send(_ phase: Int64, _ dx: Double) {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0,
                                   wheel2: Int32(dx), wheel3: 0) else { return }
            cg.flags = command ? .maskCommand : []
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
            cg.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(dx))
            if let event = NSEvent(cgEvent: cg) { web.scrollWheel(with: event) }
        }
        let step: Double = back ? 30 : -30
        send(128, 0)
        send(1, 0)
        for _ in 0..<4 {
            send(2, step)
            try await Task.sleep(for: .milliseconds(80))
        }
        try await Task.sleep(for: .milliseconds(250))
        for _ in 0..<4 { send(2, step) }
        send(4, 0)
    }

    private func waitUntil(_ what: String, _ done: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("timed out: \(what)")
    }
}
